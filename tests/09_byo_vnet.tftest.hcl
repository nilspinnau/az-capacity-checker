# =============================================================================
# Test: BYO VNet – user provides an existing VNet ID
# The module should NOT create a VNet but SHOULD create subnets inside it.
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  location        = "swedencentral"
  networking = {
    enabled                       = true
    vnet_id                       = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hub/providers/Microsoft.Network/virtualNetworks/vnet-hub"
    subnet_function_app_cidr      = "10.0.8.0/26"
    subnet_private_endpoints_cidr = "10.0.8.64/26"
    create_private_dns_zones      = true
  }
}

run "byo_vnet_no_vnet_created" {
  command = plan

  assert {
    condition     = length(azurerm_virtual_network.this) == 0
    error_message = "VNet should NOT be created in BYO VNet mode"
  }
}

run "byo_vnet_creates_subnets" {
  command = plan

  assert {
    condition     = length(azurerm_subnet.function_app) == 1
    error_message = "Function app subnet should be created inside the BYO VNet"
  }

  assert {
    condition     = length(azurerm_subnet.private_endpoints) == 1
    error_message = "PE subnet should be created inside the BYO VNet"
  }

  assert {
    condition     = azurerm_subnet.function_app[0].address_prefixes[0] == "10.0.8.0/26"
    error_message = "Function app subnet CIDR should match the provided value"
  }

  assert {
    condition     = azurerm_subnet.private_endpoints[0].address_prefixes[0] == "10.0.8.64/26"
    error_message = "PE subnet CIDR should match the provided value"
  }
}

run "byo_vnet_creates_dns_and_pes" {
  command = plan

  assert {
    condition     = length(azurerm_private_dns_zone.this) == 5
    error_message = "5 private DNS zones should be created"
  }

  assert {
    condition     = length(azurerm_private_endpoint.storage_blob) == 1
    error_message = "Storage blob PE should be created"
  }

  assert {
    condition     = length(azurerm_private_endpoint.function_app) == 1
    error_message = "Function app PE should be created"
  }

  assert {
    condition     = length(azurerm_private_endpoint.eventgrid) == 1
    error_message = "Event Grid PE should be created"
  }
}

run "byo_vnet_eventgrid_private" {
  command = plan

  assert {
    condition     = azurerm_eventgrid_topic.this.public_network_access_enabled == false
    error_message = "Event Grid should disable public access when networking is enabled"
  }
}

run "byo_vnet_function_app_private" {
  command = plan

  assert {
    condition     = azurerm_function_app_flex_consumption.this.public_network_access_enabled == false
    error_message = "Function App should disable public access when networking is enabled"
  }
}
