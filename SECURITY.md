# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in this project, please report it responsibly.

**Do NOT open a public GitHub issue for security vulnerabilities.**

Instead, please email the maintainer directly or use [GitHub's private vulnerability reporting](../../security/advisories/new).

## Security Considerations

This project is designed with security best practices:

- **Zero secrets** – All Azure SDK calls use managed identity (no keys, connection strings, or passwords stored in code or configuration)
- **Shared access keys disabled** – The storage account has `shared_access_key_enabled = false`
- **HTTPS only** – All endpoints enforce TLS
- **Infrastructure encryption** – Storage account uses infrastructure-level encryption
- **Optional VNet isolation** – Private endpoints and storage firewalls available
- **Optional AMPLS** – Route monitoring telemetry through Azure Monitor Private Link Scope
- **No basic auth** – Function App web deploy basic authentication is disabled

## What to Watch For

When deploying this project:

- Ensure your `terraform.tfvars` and `sku_config.json` are gitignored (they are by default)
- Do not commit `.tfstate` files (they contain resource IDs and configuration)
- Review role assignments in `identity.tf` – the managed identity gets `Contributor` on the checks resource group
- When using VNet mode, validate that private DNS resolution works before closing storage firewalls

## Supported Versions

Only the latest release is actively maintained.
