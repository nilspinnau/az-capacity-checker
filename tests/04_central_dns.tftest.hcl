# =============================================================================
# Test: Central DNS (create_private_dns_zones = false)
# Module creates PEs but skips DNS zone creation, VNet links and dns_zone_group.
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}
mock_provider "null" {}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  location        = "swedencentral"
  sku_config_file = "sku_config.json"
  networking = {
    enabled                  = true
    create_private_dns_zones = false
  }
}

run "central_dns_no_zones_created" {
  command = plan

  assert {
    condition     = length(azurerm_private_dns_zone.this) == 0
    error_message = "No DNS zones should be created when create_private_dns_zones = false"
  }
}

run "central_dns_no_vnet_links" {
  command = plan

  assert {
    condition     = length(azurerm_private_dns_zone_virtual_network_link.this) == 0
    error_message = "No VNet links should be created when create_private_dns_zones = false"
  }
}

run "central_dns_still_creates_vnet" {
  command = plan

  assert {
    condition     = length(azurerm_virtual_network.this) == 1
    error_message = "VNet should still be created in standalone mode even with central DNS"
  }
}

run "central_dns_still_creates_pes" {
  command = plan

  assert {
    condition     = length(azurerm_private_endpoint.storage_blob) == 1
    error_message = "Storage blob PE should still be created with central DNS"
  }

  assert {
    condition     = length(azurerm_private_endpoint.function_app) == 1
    error_message = "Function app PE should still be created with central DNS"
  }

  assert {
    condition     = length(azurerm_private_endpoint.eventgrid) == 1
    error_message = "Event grid PE should still be created with central DNS"
  }
}
