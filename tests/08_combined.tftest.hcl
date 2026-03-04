# =============================================================================
# Test: Combined – standalone networking + AMPLS + allowed_ips
# Validates that all features compose correctly.
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  location        = "swedencentral"
  allowed_ips     = ["203.0.113.10"]
  networking = {
    enabled                       = true
    vnet_address_space_cidr       = "10.3.0.0/24"
    subnet_function_app_cidr      = "10.3.0.0/26"
    subnet_private_endpoints_cidr = "10.3.0.64/26"
    create_private_dns_zones      = true
    enable_ampls                  = true
  }
  tags = {
    environment = "test"
  }
}

run "combined_creates_all_networking" {
  command = plan

  assert {
    condition     = length(azurerm_virtual_network.this) == 1
    error_message = "VNet should be created"
  }

  assert {
    condition     = length(azurerm_private_dns_zone.this) == 5
    error_message = "5 DNS zones should be created (no AMPLS zones since AMPLS is centrally managed)"
  }

  assert {
    condition     = length(azurerm_private_endpoint.storage_blob) == 1
    error_message = "Storage blob PE should be created"
  }
}

run "combined_ampls_private_ingestion" {
  command = plan

  assert {
    condition     = azurerm_application_insights.this.internet_ingestion_enabled == false
    error_message = "App Insights ingestion should be private when AMPLS enabled"
  }

  assert {
    condition     = azurerm_monitor_data_collection_endpoint.this.public_network_access_enabled == false
    error_message = "DCE should be private when AMPLS enabled"
  }
}

run "combined_eventgrid_firewall" {
  command = plan

  assert {
    condition     = azurerm_eventgrid_topic.this.public_network_access_enabled == true
    error_message = "Event Grid public access should be enabled when allowed_ips is set (firewall mode)"
  }

  assert {
    condition     = length(azurerm_eventgrid_topic.this.inbound_ip_rule) == 1
    error_message = "Event Grid should have 1 inbound IP rule from allowed_ips"
  }
}

run "combined_function_app_public" {
  command = plan

  assert {
    condition     = azurerm_function_app_flex_consumption.this.public_network_access_enabled == true
    error_message = "Function App public access should be enabled when allowed_ips is set (firewall mode)"
  }
}
