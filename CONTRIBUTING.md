# Contributing

Thank you for considering contributing to Azure SKU Availability Alert!

## Getting Started

1. Fork and clone the repository
2. Install prerequisites (see [README](README.md#prerequisites))
3. Copy example configs:
   ```bash
   cp examples/terraform.tfvars.example terraform.tfvars
   cp examples/sku_config.json sku_config.json
   ```
4. Set up Python environment:
   ```bash
   python -m venv .venv
   source .venv/bin/activate  # or .venv\Scripts\Activate.ps1 on Windows
   pip install -r tests/requirements-test.txt
   ```

## Development Workflow

### Run Terraform Tests

All Terraform tests use mock providers and require no Azure credentials:

```bash
terraform test -test-directory=tests
```

### Run Python Unit Tests

```bash
pytest tests/unit/ -v
```

### Run Integration Tests

These require a deployed environment:

```bash
terraform apply
terraform output -json > tests/integration/tf_output.json
pytest tests/integration/ -v
```

### Validate SKU Config

```bash
python scripts/validate_config.py sku_config.json
```

## Pull Request Guidelines

- Keep PRs focused on a single change
- Update tests for any new functionality
- Run `terraform validate` and `terraform fmt` before submitting
- Run `pytest tests/unit/ -v` to ensure unit tests pass
- Update the README if your change affects the public API or configuration

## Code Style

- **Terraform**: Follow [HashiCorp style conventions](https://developer.hashicorp.com/terraform/language/syntax/style)
- **Python**: Follow PEP 8; use type hints where practical

## Reporting Issues

Please use [GitHub Issues](../../issues) and include:

- Steps to reproduce
- Expected vs. actual behavior
- Terraform and Azure CLI versions (`terraform version`, `az version`)
- Relevant log output (redact subscription IDs and secrets)

## License

By contributing, you agree that your contributions will be licensed under the [MIT License](LICENSE).
