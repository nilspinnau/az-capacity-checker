output "resource_group_name" {
  description = "Name of the resource group"
  value       = azurerm_resource_group.this.name
}

output "function_app_name" {
  description = "Name of the Function App"
  value       = azurerm_function_app_flex_consumption.this.name
}

output "storage_account_name" {
  description = "Name of the Storage Account holding the SKU config"
  value       = azurerm_storage_account.this.name
}

output "eventgrid_topic_id" {
  description = "Resource ID of the Event Grid topic (use as scope for subscriptions)"
  value       = azurerm_eventgrid_topic.this.id
}

output "eventgrid_topic_endpoint" {
  description = "Event Grid topic endpoint (events are published here)"
  value       = azurerm_eventgrid_topic.this.endpoint
}

output "managed_identity_principal_id" {
  description = "Principal ID of the managed identity used by the Function App"
  value       = azurerm_user_assigned_identity.this.principal_id
}

output "config_upload_command" {
  description = "Azure CLI command to update the SKU config blob (after out-of-band changes)"
  value       = "az storage blob upload --account-name ${azurerm_storage_account.this.name} --container-name ${azurerm_storage_container.config.name} --name sku_config.json --file sku_config.json --auth-mode login --overwrite"
}

output "log_analytics_workspace_id" {
  description = "Log Analytics workspace resource ID"
  value       = azurerm_log_analytics_workspace.this.id
}

output "log_analytics_workspace_customer_id" {
  description = "Log Analytics workspace customer ID (for KQL queries via CLI)"
  value       = azurerm_log_analytics_workspace.this.workspace_id
}

output "dce_endpoint" {
  description = "Data Collection Endpoint for Logs Ingestion"
  value       = azurerm_monitor_data_collection_endpoint.this.logs_ingestion_endpoint
}

output "dcr_immutable_id" {
  description = "Data Collection Rule immutable ID"
  value       = azurerm_monitor_data_collection_rule.sku_availability.immutable_id
}

output "workbook_id" {
  description = "Resource ID of the SKU Availability Dashboard workbook"
  value       = azurerm_application_insights_workbook.dashboard.id
}

output "vnet_id" {
  description = "Resource ID of the virtual network (null when networking is disabled)"
  value       = local.vnet_id
}
