# =============================================================================
# Test: Standalone with default CIDRs (networking = { enabled = true })
# Validates that the default address space values work correctly.
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}
mock_provider "null" {}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  location        = "swedencentral"
  sku_config_file = "sku_config.json"
  networking = {
    enabled = true
  }
}

run "defaults_plan_succeeds" {
  command = plan

  assert {
    condition     = length(azurerm_virtual_network.this) == 1
    error_message = "Should create VNet with default CIDRs"
  }

  assert {
    condition     = contains(azurerm_virtual_network.this[0].address_space, "10.1.0.0/24")
    error_message = "Default VNet address space should be 10.1.0.0/24"
  }

  assert {
    condition     = contains(azurerm_subnet.function_app[0].address_prefixes, "10.1.0.0/26")
    error_message = "Default function app subnet should be 10.1.0.0/26"
  }

  assert {
    condition     = contains(azurerm_subnet.private_endpoints[0].address_prefixes, "10.1.0.64/26")
    error_message = "Default PE subnet should be 10.1.0.64/26"
  }
}

run "defaults_creates_dns" {
  command = plan

  assert {
    condition     = length(azurerm_private_dns_zone.this) == 5
    error_message = "Default standalone should create 5 DNS zones"
  }
}
