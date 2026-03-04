# -----------------------------------------------------------------------------
# User-Assigned Managed Identity + Role Assignments
# -----------------------------------------------------------------------------
resource "azurerm_user_assigned_identity" "this" {
  name                = "id-${local.name}-${local.suffix}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  tags                = var.tags
}

# Contributor on the checks RG – create/delete Capacity Reservation probes
resource "azurerm_role_assignment" "checks_contributor" {
  scope                = azurerm_resource_group.checks.id
  role_definition_name = "Contributor"
  principal_id         = azurerm_user_assigned_identity.this.principal_id
}

# Storage Blob Data Owner – runtime lease management + blob access
resource "azurerm_role_assignment" "blob_owner" {
  scope                = azurerm_storage_account.this.id
  role_definition_name = "Storage Blob Data Owner"
  principal_id         = azurerm_user_assigned_identity.this.principal_id
}

# Storage Blob Data Owner (system-assigned) – required by the Flex Consumption
# platform for internal deployment and lease operations.
resource "azurerm_role_assignment" "blob_owner_system" {
  scope                = azurerm_storage_account.this.id
  role_definition_name = "Storage Blob Data Owner"
  principal_id         = azurerm_function_app_flex_consumption.this.identity[0].principal_id
}

# Storage Table Data Contributor – read/write state table
resource "azurerm_role_assignment" "table_contributor" {
  scope                = azurerm_storage_account.this.id
  role_definition_name = "Storage Table Data Contributor"
  principal_id         = azurerm_user_assigned_identity.this.principal_id
}

# EventGrid Data Sender – publish availability events
resource "azurerm_role_assignment" "eventgrid_sender" {
  scope                = azurerm_eventgrid_topic.this.id
  role_definition_name = "EventGrid Data Sender"
  principal_id         = azurerm_user_assigned_identity.this.principal_id
}

# Monitoring Metrics Publisher – required for Logs Ingestion API
resource "azurerm_role_assignment" "metrics_publisher" {
  scope                = azurerm_monitor_data_collection_rule.sku_availability.id
  role_definition_name = "Monitoring Metrics Publisher"
  principal_id         = azurerm_user_assigned_identity.this.principal_id
}

# Monitoring Metrics Publisher on App Insights – required for AAD-based
# telemetry ingestion when using APPLICATIONINSIGHTS_AUTHENTICATION_STRING
resource "azurerm_role_assignment" "appinsights_metrics_publisher" {
  scope                = azurerm_application_insights.this.id
  role_definition_name = "Monitoring Metrics Publisher"
  principal_id         = azurerm_user_assigned_identity.this.principal_id
}
