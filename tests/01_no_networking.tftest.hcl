# =============================================================================
# Test: No networking (public mode)
# Validates that the module plans successfully with default networking
# (enabled = false) without creating any VNet, subnet, PE, or DNS resources.
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  location        = "swedencentral"
  networking      = {}
  allowed_ips     = []
  tags = {
    test = "no-networking"
  }
}

run "no_networking_plan_succeeds" {
  command = plan

  assert {
    condition     = length(azurerm_virtual_network.this) == 0
    error_message = "VNet should not be created when networking is null"
  }

  assert {
    condition     = length(azurerm_subnet.function_app) == 0
    error_message = "Function app subnet should not be created when networking is null"
  }

  assert {
    condition     = length(azurerm_subnet.private_endpoints) == 0
    error_message = "PE subnet should not be created when networking is null"
  }

  assert {
    condition     = length(azurerm_private_dns_zone.this) == 0
    error_message = "No DNS zones should be created when networking is null"
  }

  assert {
    condition     = output.vnet_id == null
    error_message = "vnet_id output should be null when networking is disabled"
  }
}

run "no_networking_eventgrid_public" {
  command = plan

  assert {
    condition     = azurerm_eventgrid_topic.this.public_network_access_enabled == true
    error_message = "Event Grid should have public access when networking is disabled"
  }
}

run "no_networking_function_app_public" {
  command = plan

  assert {
    condition     = azurerm_function_app_flex_consumption.this.public_network_access_enabled == true
    error_message = "Function App should have public access when networking is disabled"
  }
}

run "no_networking_monitoring_public" {
  command = plan

  assert {
    condition     = azurerm_application_insights.this.internet_ingestion_enabled == true
    error_message = "App Insights should allow public ingestion when AMPLS is disabled"
  }

  assert {
    condition     = azurerm_monitor_data_collection_endpoint.this.public_network_access_enabled == true
    error_message = "DCE should have public access when AMPLS is disabled"
  }
}
