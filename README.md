# Azure SKU Availability Alert

Continuously monitors Azure VM SKU capacity across regions and availability zones by performing on-demand **Capacity Reservation** probes. When availability changes, events are published to **Event Grid** for downstream automation (auto-deploy, alerting, ticketing).

## Architecture

```
┌─────────────────┐    timer     ┌──────────────────────┐
│  Azure Function  │◄────────────│  sku_config.json      │
│  (Python 3.12)   │             │  (Blob Storage)       │
└────────┬─────────┘             └──────────────────────┘
         │
         │  For each SKU + region + zone:
         │
         ├──► Create Capacity Reservation (probe)
         │    ├─ Success → available=true, delete reservation
         │    └─ Failure → available=false, record error
         │
         ├──► Compare with previous state (Table Storage)
         │
         ├──► Publish CloudEvent to Event Grid (on state change)
         │
         └──► Ingest record to Log Analytics (every check)
                  │
                  ▼
         ┌──────────────────┐
         │  Azure Workbook   │  ← Dashboard with 5 tabs
         │  (KQL queries)    │
         └──────────────────┘
```

## Dashboard Preview

The deployed Azure Monitor Workbook provides a five-tab dashboard:

| Tab | Screenshot |
|-----|-----------|
| **Current Status** | ![Current Status](docs/images/tab-current-status.png) |
| **Availability Trend** | ![Availability Trend](docs/images/tab-availability-trend.png) |
| **State Changes** | ![State Changes](docs/images/tab-state-changes.png) |
| **Error Analysis** | ![Error Analysis](docs/images/tab-error-analysis.png) |
| **Check Performance** | ![Check Performance](docs/images/tab-check-performance.png) |

### Workbook Walkthrough

![Workbook walkthrough](docs/images/workbook.gif)

## Features

- **Capacity Reservation probes** – Creates and immediately deletes capacity reservations to test real-time SKU availability without incurring VM costs.
- **Multi-region, multi-zone** – Check any VM SKU across any Azure region and availability zone.
- **Event-driven notifications** – State transitions published as CloudEvents v1.0 to Event Grid. Subscribe with webhooks, Logic Apps, Service Bus, or Azure Functions.
- **Historical analytics** – Every check result is ingested into a custom Log Analytics table (`SkuAvailability_CL`) for trending and alerting via KQL.
- **Dashboard** – Pre-built Azure Monitor Workbook with 5 tabs: Current Status, Availability Trend, State Changes, Error Analysis, and Check Performance.
- **Managed identity** – Zero secrets. Uses user-assigned managed identity for all Azure SDK calls.
- **Optional VNet isolation** – Deploy with private endpoints, DNS zones, and storage firewall. When networking is enabled without allowed IPs, Storage, Event Grid, and the Function App all disable public network access.
- **Optional AMPLS** – Route monitoring telemetry through Azure Monitor Private Link Scope.
- **Deploy scripts** – `deploy.ps1` (Windows) and `deploy.sh` (Linux/macOS) orchestrate the full workflow: tests → Terraform apply → blob upload → function deploy → integration tests. They handle temporary public-access windows for private resources and RBAC setup automatically.

## Prerequisites

- [Terraform](https://www.terraform.io/downloads) >= 1.5
- [Azure CLI](https://docs.microsoft.com/en-us/cli/azure/install-azure-cli) >= 2.50
- [Azure Functions Core Tools](https://docs.microsoft.com/en-us/azure/azure-functions/functions-run-local) v4
- Python 3.12 (for local development/testing)
- An Azure subscription with the ability to:
  - Create Capacity Reservation Groups and Capacity Reservations
  - Required resource providers registered:
    ```bash
    az provider register --namespace Microsoft.App
    az provider register --namespace Microsoft.Insights
    az provider register --namespace Microsoft.Network
    az provider register --namespace Microsoft.Storage
    az provider register --namespace Microsoft.EventGrid
    ```

## Quick Start

### 1. Clone and configure

```bash
git clone https://github.com/nilspinnau/az-capacity-checker.git
cd az-capacity-checker

# Copy example configs and fill in your values
cp examples/terraform.tfvars.example terraform.tfvars
cp examples/sku_config.json sku_config.json
```

Edit `terraform.tfvars`:

```hcl
subscription_id = "your-subscription-id"
location        = "westeurope"
```

Edit `sku_config.json` to define which SKUs to monitor:

```json
{
  "skus": [
    {
      "sku_name": "Standard_D16s_v5",
      "location": "westeurope",
      "zone": "1",
      "desired_count": 1
    }
  ]
}
```

### 2. Validate configuration

```bash
python scripts/validate_config.py sku_config.json
```

### 3. Deploy

```bash
az login

# PowerShell (Windows)
.\deploy.ps1 -VarFile terraform.tfvars -AutoApprove

# Bash (Linux/macOS)
./deploy.sh -f terraform.tfvars -a
```

The deploy script will:
1. Run Python unit tests (fast gate)
2. Run Terraform plan-level tests (mock providers)
3. Run `terraform apply` to provision infrastructure
4. Upload `sku_config.json` to Blob Storage and deploy function code
5. Run Python integration tests against the live environment

For private deployments (VNet + no allowed IPs), the scripts automatically open
public access on Storage, Event Grid, and the Function App for steps 4–5, then
re-lock everything in a `finally` block.

You can also deploy manually:

```bash
terraform init
terraform apply -var-file=terraform.tfvars

# Upload config blob
az storage blob upload \
  --account-name $(terraform output -raw storage_account_name) \
  --container-name $(terraform output -raw config_container_name) \
  --name sku_config.json --file sku_config.json \
  --auth-mode login --overwrite

# Deploy function code
cd capacity_checker
func azure functionapp publish $(terraform output -raw function_app_name) --python --build remote --nozip --force
```

### 4. Verify

```bash
# Check function app logs
func azure functionapp logstream $(terraform output -raw function_app_name)

# Query availability data
az monitor log-analytics query \
  -w $(terraform output -raw log_analytics_workspace_customer_id) \
  --analytics-query "SkuAvailability_CL | summarize arg_max(TimeGenerated, *) by SkuName, Location, Zone | project TimeGenerated, SkuName, Location, Zone, Available"
```

## Configuration

### SKU Config File (`sku_config.json`)

The function reads its check list from a JSON blob in Azure Storage. The file is uploaded by the deploy scripts and can be updated independently:

```json
{
  "skus": [
    {
      "sku_name": "Standard_D4s_v5",
      "location": "eastus",
      "zone": "1",
      "desired_count": 1
    },
    {
      "sku_name": "Standard_E8s_v5",
      "location": "westeurope",
      "zone": "",
      "desired_count": 1
    }
  ]
}
```

| Field | Required | Description |
|-------|----------|-------------|
| `sku_name` | Yes | Azure VM SKU name (e.g. `Standard_D16s_v5`) |
| `location` | Yes | Azure region (e.g. `westeurope`, `eastus`) |
| `zone` | No | Availability zone (`"1"`, `"2"`, `"3"`, or `""` for regional) |
| `desired_count` | No | Number of instances to probe (default: `1`) |

To update the checks without re-running Terraform:

```bash
# Edit sku_config.json locally, then:
az storage blob upload \
  --account-name $(terraform output -raw storage_account_name) \
  --container-name $(terraform output -raw config_container_name) \
  --name sku_config.json \
  --file sku_config.json \
  --auth-mode login \
  --overwrite
```

### Terraform Variables

| Variable | Type | Default | Description |
|----------|------|---------|-------------|
| `subscription_id` | `string` | — | **(required)** Azure subscription ID |
| `location` | `string` | `germanywestcentral` | Region for monitoring infrastructure |
| `resource_group_name` | `string` | `rg-sku-availability-alert` | Resource group name |
| `check_interval_cron` | `string` | `0 */5 * * * *` | Check frequency (NCronTab format) |
| `tags` | `map(string)` | `{}` | Tags applied to all resources |
| `allowed_ips` | `list(string)` | `[]` | IPs allowed through PaaS firewalls (storage, Event Grid, Function App) – works without networking |
| `networking` | `object` | `{}` | VNet + private endpoints config; set `enabled = true` to activate |
| `networking.enabled` | `bool` | `false` | Enable VNet integration and private endpoints |
| `networking.enable_ampls` | `bool` | `false` | Central AMPLS exists – set monitoring to private-only ingestion (requires networking) |

### Event Grid

The function publishes `SKU.Availability.Changed` CloudEvents on state transitions. See [subscriptions.tf](subscriptions.tf) for examples of how to route events to:

- Webhooks (Logic Apps, external APIs)
- Azure Service Bus (queues / topics)
- Azure Storage Queues
- Azure Functions

For a complete, deployable example that subscribes to availability events and posts a Teams Adaptive Card via a Logic App, see [examples/eventgrid_consumer/](examples/eventgrid_consumer/).

**Event schema:**

```json
{
  "type": "SKU.Availability.Changed",
  "source": "/subscriptions/{sub-id}/skucheck",
  "subject": "Standard_D16s_v5/westeurope/1",
  "data": {
    "sku_name": "Standard_D16s_v5",
    "location": "westeurope",
    "zone": "1",
    "desired_count": 1,
    "available": true,
    "checked_at": "2026-03-02T10:30:00Z"
  }
}
```

## Testing

### Terraform Tests

Plan-level tests (56 test blocks across 11 files) that validate all networking modes, DNS strategies, AMPLS, variable validations, and combined configurations using mocked providers (no Azure credentials needed):

```bash
terraform test
```

### Unit Tests

```bash
pip install -r tests/requirements-test.txt
pytest tests/unit/ -v
```

### Integration Tests

Requires a deployed environment. The deploy scripts run these automatically, but you can also run them manually:

```bash
terraform output -json > tests/integration/tf_output.json
pytest tests/integration/ -v
```

Integration test records are tagged with `[INTEGRATION_TEST]` in the `ErrorMessage` field. A session-scoped pytest finalizer automatically submits a Log Analytics purge request after tests complete to clean up test data.

### Inject Dummy Data

Populate the dashboard with synthetic data for demo or testing:

```bash
python scripts/ingest_dummy_data.py --tf-output tests/integration/tf_output.json --records 200 --hours 48
```

### Test Event Grid

Publish test events to verify your Event Grid subscriptions:

```bash
python scripts/test_eventgrid.py --tf-output tests/integration/tf_output.json
```

### Validate Config

Check your `sku_config.json` before deploying:

```bash
python scripts/validate_config.py sku_config.json
```

## Project Structure

```
├── capacity_checker/          # Azure Function source
│   ├── function_app.py        # Main function (timer-triggered)
│   ├── host.json              # Function host configuration
│   └── requirements.txt       # Python dependencies
├── deploy.ps1                 # Full deployment script (PowerShell)
├── deploy.sh                  # Full deployment script (Bash)
├── docs/
│   └── images/                # Screenshots & GIFs for the README
├── examples/
│   ├── eventgrid_consumer/    # Example: subscribe to events & notify
│   ├── sku_config.json        # Example SKU config
│   ├── terraform.tfvars.example
│   └── kql_queries.kql        # Example KQL queries
├── scripts/
│   ├── ingest_dummy_data.py   # Inject synthetic data for testing
│   ├── test_eventgrid.py      # Publish test events
│   └── validate_config.py     # Validate sku_config.json
├── tests/
│   ├── *.tftest.hcl           # Terraform plan-level tests (11 files, 56 blocks)
│   ├── unit/                  # Python unit tests (no Azure calls)
│   └── integration/           # Integration tests (6 tests, auto-cleanup)
├── main.tf                    # Core resources, naming, resource groups
├── function_app.tf            # Function App (Flex Consumption)
├── storage.tf                 # Storage account + containers
├── monitoring.tf              # Log Analytics, App Insights, DCE/DCR
├── eventgrid.tf               # Event Grid topic
├── identity.tf                # Managed identity + RBAC role assignments
├── network.tf                 # VNet + subnets (optional)
├── private_endpoints.tf       # Private endpoints + DNS zones (optional)
├── workbook.tf                # Azure Monitor Workbook dashboard
├── subscriptions.tf           # Event Grid subscription examples
├── variables.tf               # Input variables
├── outputs.tf                 # Output values
├── providers.tf               # Provider configuration
└── sku_config.json            # Your SKU check configuration (gitignored)
```

## Networking Modes

### Public (default)

All resources are publicly accessible. Suitable for testing and non-sensitive workloads.

```hcl
# networking.enabled defaults to false – no VNet created
```

### Standalone VNet + Private Endpoints

Module creates a VNet, subnets, private DNS zones, and private endpoints:

```hcl
networking = { enabled = true }
# Or with custom address spaces:
networking = {
  enabled                       = true
  vnet_address_space_cidr       = "10.1.0.0/24"
  subnet_function_app_cidr      = "10.1.0.0/26"
  subnet_private_endpoints_cidr = "10.1.0.64/26"
}
```

### BYO VNet (hub-spoke)

Provide an existing VNet ID — the module creates subnets inside it:

```hcl
networking = {
  enabled                       = true
  vnet_id                       = "/subscriptions/.../virtualNetworks/vnet-hub"
  subnet_function_app_cidr      = "10.0.8.0/26"
  subnet_private_endpoints_cidr = "10.0.8.64/26"
}
```

### BYO Subnets (full enterprise)

Provide existing subnet IDs – the module only creates private endpoints:

```hcl
networking = {
  enabled                     = true
  subnet_function_app_id      = "/subscriptions/.../subnets/snet-func"
  subnet_private_endpoints_id = "/subscriptions/.../subnets/snet-pe"
}
```

### Private DNS Zones

Two strategies for DNS resolution of private endpoints:

**Decentral (default)** – the module creates private DNS zones for every PE
and links them to the VNet:

```hcl
networking = { enabled = true }   # create_private_dns_zones defaults to true
```

**Central / Azure Policy** – your hub manages DNS zones centrally and Azure
Policy auto-creates A-records when PEs appear. The module skips DNS zone
creation, VNet links, and `private_dns_zone_group` blocks:

```hcl
networking = {
  enabled                     = true
  subnet_function_app_id      = "/subscriptions/.../subnets/snet-func"
  subnet_private_endpoints_id = "/subscriptions/.../subnets/snet-pe"
  create_private_dns_zones    = false
}
```

### Central AMPLS

If a centrally managed Azure Monitor Private Link Scope (AMPLS) already exists
in your environment (managed by a platform team), set `enable_ampls = true`
inside the `networking` object to switch App Insights and DCE to private-only
ingestion. The module does **not** create the AMPLS or its scoped services –
it only disables public endpoints so telemetry flows through the existing AMPLS.
AMPLS requires networking to be enabled:

```hcl
networking = {
  enabled      = true
  enable_ampls = true
}
```

## Troubleshooting

### Function not running

```bash
# Check function app status
az functionapp show --name $(terraform output -raw function_app_name) \
  --resource-group $(terraform output -raw resource_group_name) \
  --query "state" -o tsv

# Stream logs
func azure functionapp logstream $(terraform output -raw function_app_name)
```

### No data in Log Analytics

- Data takes 5-10 minutes to appear after first ingestion
- Check the DCE/DCR configuration in App Insights
- Verify the managed identity has `Monitoring Metrics Publisher` on the DCR

### BadRequest errors in logs

Usually indicates a zone mismatch – a non-zonal SKU check was sent to a zonal Capacity Reservation Group. Ensure `zone` is set to `""` for non-zonal checks.

## Contributing

Contributions are welcome! Please see [CONTRIBUTING.md](CONTRIBUTING.md) for development setup, testing instructions, and PR guidelines.

## Security

To report vulnerabilities or learn about the security model, see [SECURITY.md](SECURITY.md).

## License

This project is licensed under the [MIT License](LICENSE).
