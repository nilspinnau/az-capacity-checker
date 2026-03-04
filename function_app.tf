# -----------------------------------------------------------------------------
# Function App – Flex Consumption plan, Python 3.12, timer-triggered
# -----------------------------------------------------------------------------
resource "azurerm_service_plan" "this" {
  name                = "asp-${local.name}-${local.suffix}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  os_type             = "Linux"
  sku_name            = "FC1"
  tags                = var.tags
}

resource "azurerm_function_app_flex_consumption" "this" {
  name                = "func-${local.name}-${local.suffix}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  service_plan_id     = azurerm_service_plan.this.id

  storage_container_type            = "blobContainer"
  storage_container_endpoint        = "${azurerm_storage_account.this.primary_blob_endpoint}${azurerm_storage_container.deployments.name}"
  storage_authentication_type       = "UserAssignedIdentity"
  storage_user_assigned_identity_id = azurerm_user_assigned_identity.this.id

  runtime_name    = "python"
  runtime_version = "3.12"

  maximum_instance_count = 2
  instance_memory_in_mb  = 2048

  https_only = true

  webdeploy_publish_basic_authentication_enabled = false

  identity {
    type         = "SystemAssigned, UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.this.id]
  }

  virtual_network_subnet_id = local.subnet_function_app_id

  site_config {
    application_insights_connection_string = azurerm_application_insights.this.connection_string
  }

  app_settings = {
    # Identity-based storage connection for the runtime
    "AzureWebJobsStorage"              = ""
    "AzureWebJobsStorage__accountName" = azurerm_storage_account.this.name
    "AzureWebJobsStorage__credential"  = "managedidentity"
    "AzureWebJobsStorage__clientId"    = azurerm_user_assigned_identity.this.client_id

    # Application config
    "STORAGE_ACCOUNT_NAME"       = azurerm_storage_account.this.name
    "CONFIG_CONTAINER_NAME"      = azurerm_storage_container.config.name
    "CONFIG_BLOB_NAME"           = "sku_config.json"
    "AZURE_SUBSCRIPTION_ID"      = data.azurerm_client_config.current.subscription_id
    "CHECKS_RESOURCE_GROUP_NAME" = azurerm_resource_group.checks.name
    "EVENTGRID_TOPIC_ENDPOINT"   = azurerm_eventgrid_topic.this.endpoint
    "STATE_TABLE_NAME"           = "skuavailabilitystate"
    "SCHEDULE"                   = var.check_interval_cron

    # Logs Ingestion API
    "DCE_ENDPOINT" = azurerm_monitor_data_collection_endpoint.this.logs_ingestion_endpoint
    "DCR_RULE_ID"  = azurerm_monitor_data_collection_rule.sku_availability.immutable_id
    "DCR_STREAM"   = "Custom-SkuAvailability_CL"

    # Application Insights – AAD auth via user-assigned MI.
    # Note: the connection string is set via site_config.application_insights_connection_string
    # above; do NOT duplicate it here as an app setting or it will drift on every plan.
    "APPLICATIONINSIGHTS_AUTHENTICATION_STRING" = "Authorization=AAD;ClientId=${azurerm_user_assigned_identity.this.client_id}"

    # Managed identity
    "AZURE_CLIENT_ID" = azurerm_user_assigned_identity.this.client_id
  }

  tags = var.tags

  depends_on = [
    azurerm_role_assignment.blob_owner
  ]
}

# Deploy the function code via Azure Functions Core Tools (AAD auth, no basic auth).
resource "null_resource" "function_deploy" {

  triggers = {
    code_hash         = filesha256("${path.module}/capacity_checker/function_app.py")
    requirements_hash = filesha256("${path.module}/capacity_checker/requirements.txt")
    host_hash         = filesha256("${path.module}/capacity_checker/host.json")
  }

  provisioner "local-exec" {
    command     = "func azure functionapp publish ${azurerm_function_app_flex_consumption.this.name} --python --build remote --nozip --force"
    working_dir = "${path.module}/capacity_checker"
  }

  depends_on = [
    azurerm_function_app_flex_consumption.this,
    azurerm_role_assignment.blob_owner,
    # When networking is enabled, ensure PEs + DNS are ready so Kudu routes
    # storage writes through VNet → PE (PE traffic bypasses the firewall).
    azurerm_private_endpoint.storage_blob,
    azurerm_private_endpoint.storage_table,
    azurerm_private_endpoint.storage_queue,
    azurerm_private_dns_zone_virtual_network_link.this,
  ]
}
