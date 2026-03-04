# Event Grid Consumer Example

This example subscribes to the SKU Availability Alert Event Grid topic and
posts a **Microsoft Teams Adaptive Card** when a monitored SKU **becomes available**.

## Architecture

```
Event Grid Topic ──► Event Grid Subscription ──► Logic App (HTTP trigger)
                     (filter: available=true)         │
                                                      ▼
                                                 Teams Adaptive Card
```

## Prerequisites

1. The main SKU Availability Alert module must be deployed first.
2. Note the `eventgrid_topic_id` output:
   ```bash
   cd <main-module-dir>
   terraform output eventgrid_topic_id
   ```

## Deploy

```bash
cd examples/eventgrid_consumer

# Copy and fill in variables
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your values

terraform init
terraform apply
```

## What it does

1. Creates a **Logic App** with an HTTP trigger
2. Creates an **Event Grid subscription** on the SKU availability topic with:
   - `CloudEventSchemaV1_0` delivery schema
   - Advanced filter: `data.available == true` (only "became available" events)
   - Optional SKU name filter via `sku_filter` variable
3. When a SKU becomes available, the Logic App posts an Adaptive Card to your Teams channel

## Event payload

The Logic App receives CloudEvents like this:

```json
{
  "id": "1ea1c744-36f8-4c4d-88b1-88c24f752f2f",
  "source": "/subscriptions/<sub-id>/skucheck",
  "type": "SKU.Availability.Changed",
  "subject": "Standard_D4s_v5/eastus/1",
  "specversion": "1.0",
  "time": "2026-03-03T20:30:12.631551Z",
  "data": {
    "sku_name": "Standard_D4s_v5",
    "location": "eastus",
    "zone": "1",
    "desired_count": 1,
    "available": true,
    "checked_at": "2026-03-03T20:30:12.631512+00:00"
  }
}
```

## Customization

- **Different actions**: Replace the Logic App with an Azure Function,
  webhook, or Service Bus queue. See `subscriptions.tf` in the main module
  for more destination examples.
- **Filter by region**: Add a `subject_filter` to the Event Grid subscription:
  ```hcl
  subject_filter {
    subject_begins_with = "Standard_D4s_v5/eastus"
  }
  ```
- **Filter by SKU**: Use the `sku_filter` variable to limit to specific SKUs.
- **Auto-provision**: Instead of sending email, trigger an ARM/Terraform
  deployment to automatically create VMs when capacity is available.

## Variables

| Name | Description | Required | Default |
|------|-------------|:--------:|---------|
| `subscription_id` | Azure subscription ID | Yes | — |
| `eventgrid_topic_id` | Event Grid topic resource ID (from main module output) | Yes | — |
| `notification_url` | Teams Incoming Webhook URL (channel > Connectors > Incoming Webhook) | Yes | — |
| `location` | Azure region | No | `swedencentral` |
| `resource_group_name` | Resource group for consumer resources | No | `rg-sku-alert-consumer` |
| `sku_filter` | List of SKU names to filter (empty = all) | No | `[]` |
| `tags` | Tags for all resources | No | `{}` |
