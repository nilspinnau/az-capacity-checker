# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/),
and this project adheres to [Semantic Versioning](https://semver.org/).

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
