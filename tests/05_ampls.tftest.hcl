# =============================================================================
# Test: AMPLS – centrally managed (networking.enable_ampls = true)
# Monitoring resources switch to private-only ingestion.
# No AMPLS resource is created by the module.
# AMPLS requires networking to be enabled (non-null).
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}
mock_provider "null" {}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  location        = "swedencentral"
  sku_config_file = "sku_config.json"
  networking = {
    enabled      = true
    enable_ampls = true
  }
}

run "ampls_disables_public_ingestion" {
  command = plan

  assert {
    condition     = azurerm_application_insights.this.internet_ingestion_enabled == false
    error_message = "App Insights should disable public ingestion when AMPLS is enabled"
  }

  assert {
    condition     = azurerm_monitor_data_collection_endpoint.this.public_network_access_enabled == false
    error_message = "DCE should disable public access when AMPLS is enabled"
  }
}

run "ampls_requires_networking" {
  command = plan

  # AMPLS is part of the networking object, so networking resources are created
  assert {
    condition     = length(azurerm_virtual_network.this) == 1
    error_message = "VNet should be created when networking is enabled with AMPLS"
  }

  assert {
    condition     = azurerm_application_insights.this.internet_ingestion_enabled == false
    error_message = "AMPLS should disable public ingestion"
  }
}

run "ampls_disabled_by_default" {
  command = plan

  variables {
    networking = {
      enabled = true
    }
  }

  assert {
    condition     = azurerm_application_insights.this.internet_ingestion_enabled == true
    error_message = "App Insights should allow public ingestion when enable_ampls defaults to false"
  }

  assert {
    condition     = azurerm_monitor_data_collection_endpoint.this.public_network_access_enabled == true
    error_message = "DCE should have public access when enable_ampls defaults to false"
  }
}
