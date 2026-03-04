# =============================================================================
# Test: Resource configuration – tags, naming, app_settings, RBAC, outputs
# Validates that resources are correctly configured regardless of tenant/user.
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}
mock_provider "null" {}

variables {
  subscription_id     = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  location            = "westeurope"
  resource_group_name = "rg-custom-test"
  check_interval_cron = "0 0 */2 * * *"
  sku_config_file     = "sku_config.json"
  networking          = {}
  allowed_ips         = []
  tags = {
    environment = "test"
    project     = "sku-alert"
    owner       = "ci-pipeline"
  }
}

# ── Tags propagation ────────────────────────────────────────────────────────

run "tags_propagate_to_resource_group" {
  command = plan

  assert {
    condition     = azurerm_resource_group.this.tags["environment"] == "test"
    error_message = "Tags should propagate to the main resource group"
  }

  assert {
    condition     = azurerm_resource_group.checks.tags["environment"] == "test"
    error_message = "Tags should propagate to the checks resource group"
  }
}

run "tags_propagate_to_all_resources" {
  command = plan

  assert {
    condition     = azurerm_storage_account.this.tags["project"] == "sku-alert"
    error_message = "Tags should propagate to storage account"
  }

  assert {
    condition     = azurerm_service_plan.this.tags["project"] == "sku-alert"
    error_message = "Tags should propagate to app service plan"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.tags["project"] == "sku-alert"
    error_message = "Tags should propagate to function app"
  }

  assert {
    condition     = azurerm_user_assigned_identity.this.tags["project"] == "sku-alert"
    error_message = "Tags should propagate to managed identity"
  }

  assert {
    condition     = azurerm_log_analytics_workspace.this.tags["project"] == "sku-alert"
    error_message = "Tags should propagate to Log Analytics workspace"
  }

  assert {
    condition     = azurerm_application_insights.this.tags["project"] == "sku-alert"
    error_message = "Tags should propagate to Application Insights"
  }

  assert {
    condition     = azurerm_eventgrid_topic.this.tags["project"] == "sku-alert"
    error_message = "Tags should propagate to Event Grid topic"
  }
}

# ── Resource naming ─────────────────────────────────────────────────────────

run "resource_group_name_matches_variable" {
  command = plan

  assert {
    condition     = azurerm_resource_group.this.name == "rg-custom-test"
    error_message = "RG name should match the resource_group_name variable"
  }

  assert {
    condition     = azurerm_resource_group.checks.name == "rg-custom-test-checks"
    error_message = "Checks RG name should be main RG name + '-checks'"
  }
}

run "storage_account_naming_pattern" {
  command = plan

  # The name is "${local.name}${local.suffix}" = "skucheck" + 8-hex-chars.
  # We can't evaluate the final value at plan time (random_id is unknown),
  # but we can verify the account_tier and replication type are correct.
  assert {
    condition     = azurerm_storage_account.this.account_tier == "Standard"
    error_message = "Storage account tier should be Standard"
  }

  assert {
    condition     = azurerm_storage_account.this.account_replication_type == "LRS"
    error_message = "Storage account replication should be LRS"
  }

  assert {
    condition     = azurerm_storage_account.this.local_user_enabled == false
    error_message = "Local user should be disabled"
  }
}

run "location_propagates_to_resources" {
  command = plan

  assert {
    condition     = azurerm_resource_group.this.location == "westeurope"
    error_message = "Resource group location should match the location variable"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.location == "westeurope"
    error_message = "Function app location should match the location variable"
  }
}

# ── Function App configuration ──────────────────────────────────────────────

run "function_app_runtime_config" {
  command = plan

  assert {
    condition     = azurerm_function_app_flex_consumption.this.runtime_name == "python"
    error_message = "Function app runtime should be Python"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.runtime_version == "3.12"
    error_message = "Function app should use Python 3.12"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.https_only == true
    error_message = "Function app should enforce HTTPS"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.maximum_instance_count == 2
    error_message = "Function app max instance count should be 2"
  }
}

run "function_app_settings_correct" {
  command = plan

  assert {
    condition     = azurerm_function_app_flex_consumption.this.app_settings["SCHEDULE"] == "0 0 */2 * * *"
    error_message = "SCHEDULE app setting should match check_interval_cron variable"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.app_settings["CONFIG_BLOB_NAME"] == "sku_config.json"
    error_message = "CONFIG_BLOB_NAME should be sku_config.json"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.app_settings["STATE_TABLE_NAME"] == "skuavailabilitystate"
    error_message = "STATE_TABLE_NAME should be skuavailabilitystate"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.app_settings["DCR_STREAM"] == "Custom-SkuAvailability_CL"
    error_message = "DCR_STREAM should be Custom-SkuAvailability_CL"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.app_settings["CONFIG_CONTAINER_NAME"] == "sku-config"
    error_message = "CONFIG_CONTAINER_NAME should be sku-config"
  }
}

run "function_app_identity_based_storage" {
  command = plan

  assert {
    condition     = azurerm_function_app_flex_consumption.this.app_settings["AzureWebJobsStorage__credential"] == "managedidentity"
    error_message = "Function app should use managed identity for AzureWebJobsStorage"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.storage_authentication_type == "UserAssignedIdentity"
    error_message = "Storage auth should use User Assigned Identity"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.storage_container_type == "blobContainer"
    error_message = "Storage container type should be blobContainer"
  }
}

# ── Storage hardening ───────────────────────────────────────────────────────

run "storage_account_hardened" {
  command = plan

  assert {
    condition     = azurerm_storage_account.this.shared_access_key_enabled == false
    error_message = "Shared access keys should be disabled"
  }

  assert {
    condition     = azurerm_storage_account.this.allow_nested_items_to_be_public == false
    error_message = "Public blob access should be disabled"
  }

  assert {
    condition     = azurerm_storage_account.this.https_traffic_only_enabled == true
    error_message = "HTTPS-only traffic should be enforced"
  }

  assert {
    condition     = azurerm_storage_account.this.infrastructure_encryption_enabled == true
    error_message = "Infrastructure encryption should be enabled"
  }

  assert {
    condition     = azurerm_storage_account.this.default_to_oauth_authentication == true
    error_message = "OAuth authentication should be the default"
  }
}

# ── RBAC role assignments ───────────────────────────────────────────────────

run "rbac_roles_exist" {
  command = plan

  assert {
    condition     = azurerm_role_assignment.checks_contributor.role_definition_name == "Contributor"
    error_message = "Checks RG should have Contributor role"
  }

  assert {
    condition     = azurerm_role_assignment.blob_owner.role_definition_name == "Storage Blob Data Owner"
    error_message = "UAI should have Storage Blob Data Owner on storage"
  }

  assert {
    condition     = azurerm_role_assignment.table_contributor.role_definition_name == "Storage Table Data Contributor"
    error_message = "UAI should have Storage Table Data Contributor on storage"
  }

  assert {
    condition     = azurerm_role_assignment.eventgrid_sender.role_definition_name == "EventGrid Data Sender"
    error_message = "UAI should have EventGrid Data Sender on topic"
  }

  assert {
    condition     = azurerm_role_assignment.metrics_publisher.role_definition_name == "Monitoring Metrics Publisher"
    error_message = "UAI should have Monitoring Metrics Publisher on DCR"
  }

  assert {
    condition     = azurerm_role_assignment.appinsights_metrics_publisher.role_definition_name == "Monitoring Metrics Publisher"
    error_message = "UAI should have Monitoring Metrics Publisher on App Insights"
  }
}

# ── Outputs ─────────────────────────────────────────────────────────────────

run "outputs_are_populated" {
  command = plan

  # Only check outputs whose values are known at plan time.
  # Resource IDs / computed properties (eventgrid_topic_id, managed_identity_principal_id,
  # dce_endpoint, dcr_immutable_id, workbook_id) are unknown during plan with mock providers.

  assert {
    condition     = output.resource_group_name == "rg-custom-test"
    error_message = "resource_group_name output should match"
  }

  assert {
    condition     = output.vnet_id == null
    error_message = "vnet_id should be null when networking is disabled"
  }
}

# ── Monitoring configuration ────────────────────────────────────────────────

run "monitoring_resources_configured" {
  command = plan

  assert {
    condition     = azurerm_log_analytics_workspace.this.retention_in_days == 30
    error_message = "Log Analytics retention should be 30 days"
  }

  assert {
    condition     = azurerm_eventgrid_topic.this.input_schema == "CloudEventSchemaV1_0"
    error_message = "Event Grid should use CloudEvents v1.0 schema"
  }
}
