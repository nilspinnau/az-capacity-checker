# =============================================================================
# Test: Standalone networking (module creates VNet + subnets + DNS + PEs)
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  location        = "swedencentral"
  networking = {
    enabled                       = true
    vnet_address_space_cidr       = "10.2.0.0/24"
    subnet_function_app_cidr      = "10.2.0.0/26"
    subnet_private_endpoints_cidr = "10.2.0.64/26"
  }
}

run "standalone_creates_vnet" {
  command = plan

  assert {
    condition     = length(azurerm_virtual_network.this) == 1
    error_message = "Standalone mode should create exactly one VNet"
  }

  assert {
    condition     = contains(azurerm_virtual_network.this[0].address_space, "10.2.0.0/24")
    error_message = "VNet should use the configured address space"
  }
}

run "standalone_creates_subnets" {
  command = plan

  assert {
    condition     = length(azurerm_subnet.function_app) == 1
    error_message = "Should create function app subnet"
  }

  assert {
    condition     = length(azurerm_subnet.private_endpoints) == 1
    error_message = "Should create PE subnet"
  }

  assert {
    condition     = contains(azurerm_subnet.function_app[0].address_prefixes, "10.2.0.0/26")
    error_message = "Function app subnet should use configured CIDR"
  }

  assert {
    condition     = contains(azurerm_subnet.private_endpoints[0].address_prefixes, "10.2.0.64/26")
    error_message = "PE subnet should use configured CIDR"
  }
}

run "standalone_creates_dns_zones" {
  command = plan

  # 5 base zones: blob, table, queue, sites, eventgrid
  assert {
    condition     = length(azurerm_private_dns_zone.this) == 5
    error_message = "Standalone mode should create 5 private DNS zones"
  }
}

run "standalone_creates_vnet_links" {
  command = plan

  assert {
    condition     = length(azurerm_private_dns_zone_virtual_network_link.this) == 5
    error_message = "Should create 5 VNet links for DNS zones"
  }
}

run "standalone_creates_private_endpoints" {
  command = plan

  assert {
    condition     = length(azurerm_private_endpoint.storage_blob) == 1
    error_message = "Should create storage blob PE"
  }

  assert {
    condition     = length(azurerm_private_endpoint.storage_table) == 1
    error_message = "Should create storage table PE"
  }

  assert {
    condition     = length(azurerm_private_endpoint.storage_queue) == 1
    error_message = "Should create storage queue PE"
  }

  assert {
    condition     = length(azurerm_private_endpoint.function_app) == 1
    error_message = "Should create function app PE"
  }

  assert {
    condition     = length(azurerm_private_endpoint.eventgrid) == 1
    error_message = "Should create event grid PE"
  }
}

run "standalone_storage_fully_private" {
  command = plan

  assert {
    condition     = length(azurerm_storage_account_network_rules.this) == 0
    error_message = "Should NOT create storage network rules without allowed_ips"
  }

  assert {
    condition     = azurerm_storage_account.this.public_network_access_enabled == false
    error_message = "Storage should be fully private (public_network_access_enabled = false)"
  }
}

run "standalone_eventgrid_private" {
  command = plan

  assert {
    condition     = azurerm_eventgrid_topic.this.public_network_access_enabled == false
    error_message = "Event Grid should disable public access when networking is enabled"
  }
}

run "standalone_function_app_private" {
  command = plan

  assert {
    condition     = azurerm_function_app_flex_consumption.this.public_network_access_enabled == false
    error_message = "Function App should disable public access when networking is enabled"
  }
}
