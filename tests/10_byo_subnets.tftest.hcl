# =============================================================================
# Test: BYO Subnets – user provides existing subnet IDs
# The module should NOT create VNet or subnets, but SHOULD create PEs.
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  location        = "swedencentral"
  networking = {
    enabled                     = true
    subnet_function_app_id      = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hub/providers/Microsoft.Network/virtualNetworks/vnet-hub/subnets/snet-func"
    subnet_private_endpoints_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hub/providers/Microsoft.Network/virtualNetworks/vnet-hub/subnets/snet-pe"
    create_private_dns_zones    = true
  }
}

run "byo_subnets_no_vnet_or_subnets_created" {
  command = plan

  assert {
    condition     = length(azurerm_virtual_network.this) == 0
    error_message = "VNet should NOT be created in BYO Subnets mode"
  }

  assert {
    condition     = length(azurerm_subnet.function_app) == 0
    error_message = "Function app subnet should NOT be created in BYO Subnets mode"
  }

  assert {
    condition     = length(azurerm_subnet.private_endpoints) == 0
    error_message = "PE subnet should NOT be created in BYO Subnets mode"
  }
}

run "byo_subnets_creates_pes" {
  command = plan

  assert {
    condition     = length(azurerm_private_endpoint.storage_blob) == 1
    error_message = "Storage blob PE should still be created"
  }

  assert {
    condition     = length(azurerm_private_endpoint.storage_table) == 1
    error_message = "Storage table PE should still be created"
  }

  assert {
    condition     = length(azurerm_private_endpoint.storage_queue) == 1
    error_message = "Storage queue PE should still be created"
  }

  assert {
    condition     = length(azurerm_private_endpoint.function_app) == 1
    error_message = "Function app PE should still be created"
  }

  assert {
    condition     = length(azurerm_private_endpoint.eventgrid) == 1
    error_message = "Event Grid PE should still be created"
  }
}

run "byo_subnets_creates_dns_zones" {
  command = plan

  assert {
    condition     = length(azurerm_private_dns_zone.this) == 5
    error_message = "5 DNS zones should be created when create_private_dns_zones = true"
  }
}

run "byo_subnets_eventgrid_private" {
  command = plan

  assert {
    condition     = azurerm_eventgrid_topic.this.public_network_access_enabled == false
    error_message = "Event Grid should disable public access when networking is enabled"
  }
}

run "byo_subnets_function_app_private" {
  command = plan

  assert {
    condition     = azurerm_function_app_flex_consumption.this.public_network_access_enabled == false
    error_message = "Function App should disable public access when networking is enabled"
  }
}

# --- Test with central DNS (no zones created) ---

run "byo_subnets_central_dns" {
  command = plan

  variables {
    networking = {
      enabled                     = true
      subnet_function_app_id      = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hub/providers/Microsoft.Network/virtualNetworks/vnet-hub/subnets/snet-func"
      subnet_private_endpoints_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hub/providers/Microsoft.Network/virtualNetworks/vnet-hub/subnets/snet-pe"
      create_private_dns_zones    = false
    }
  }

  assert {
    condition     = length(azurerm_private_dns_zone.this) == 0
    error_message = "No DNS zones when create_private_dns_zones = false"
  }

  assert {
    condition     = length(azurerm_private_dns_zone_virtual_network_link.this) == 0
    error_message = "No VNet links when create_private_dns_zones = false"
  }

  assert {
    condition     = length(azurerm_private_endpoint.storage_blob) == 1
    error_message = "PEs should still be created even with central DNS"
  }
}
