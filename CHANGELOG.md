# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/),
and this project adheres to [Semantic Versioning](https://semver.org/).

## [1.1.0] – 2026-03-05

### Added

- **Deploy scripts** (`deploy.ps1`, `deploy.sh`) – full 5-step deployment workflow:
  unit tests → Terraform tests → apply → blob upload & function deploy → integration tests.
  Scripts handle temporary public-access windows for private resources and RBAC setup
  for integration tests automatically
- Function App `public_network_access_enabled` – follows the same logic as Storage and
  Event Grid: disabled when networking is enabled without allowed IPs
- Integration test auto-cleanup – test records are tagged with `[INTEGRATION_TEST]` in
  `ErrorMessage`; a session-scoped pytest finalizer submits a Log Analytics purge request
  after tests complete
- 8 new Terraform test blocks for Function App public network access assertions
  (56 total, up from 48)
- New outputs: `config_container_name`, `networking_enabled`

### Changed

- **Blob upload and function deploy moved out of Terraform** into deploy scripts.
  Removed `azurerm_storage_blob.sku_config`, `null_resource.function_deploy`,
  `var.sku_config_file`, and the `hashicorp/null` provider
- Identity simplified to **UserAssigned only** (removed SystemAssigned). The UAI handles
  deployment storage (`storage_authentication_type = "UserAssignedIdentity"`), runtime
  (`AzureWebJobsStorage__clientId`), and app code (`AZURE_CLIENT_ID`)
- RBAC roles corrected per Microsoft docs: `Storage Blob Data Owner` → `Storage Blob Data
  Contributor` (covers both deployment storage and config reads)
- Storage account fully private (`public_network_access_enabled = false`) when networking
  is enabled and no `allowed_ips` are set
- Integration test failures are non-fatal in deploy scripts (warn and continue to cleanup)
- RBAC propagation wait increased from 60s to 120s in deploy scripts

### Removed

- `hashicorp/null` provider dependency
- `var.sku_config_file` variable
- System-assigned identity and its `Storage Blob Data Contributor` role assignment

## [1.0.0] – 2026-03-03

### Added

- Timer-triggered Azure Function (Python 3.12, Flex Consumption) that probes SKU
  availability via on-demand Capacity Reservations
- Event Grid topic (CloudEvents v1.0) for real-time availability-change notifications
- Log Analytics custom table (`SkuAvailability_CL`) with Data Collection Rule / Endpoint
- Azure Monitor Workbook with five dashboard tabs: Current Status, Availability Trend,
  State Changes, Error Analysis, Check Performance
- State tracking in Azure Table Storage to detect transitions (became_available,
  became_unavailable)
- Identity-based authentication throughout (User-Assigned Managed Identity, no shared keys)
- Storage account hardening (shared keys disabled, HTTPS-only, infrastructure encryption)
- Four networking modes: public, standalone VNet, BYO VNet, BYO Subnets
- Optional private endpoints for Storage (blob/table/queue), Function App, and Event Grid
- Optional Azure Monitor Private Link Scope (AMPLS) integration
- Private DNS zone management with central DNS opt-out for hub-spoke topologies
- 48 Terraform test run blocks across 11 test files (mock providers, plan-only)
- 68 Python unit tests covering all function helpers and end-to-end timer orchestration
- Helper scripts: `validate_config.py`, `test_eventgrid.py`, `ingest_dummy_data.py`
- Example configs: `terraform.tfvars.example`, `sku_config.json`, `kql_queries.kql`
