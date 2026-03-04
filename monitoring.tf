# -----------------------------------------------------------------------------
# Log Analytics + Application Insights
# -----------------------------------------------------------------------------
resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${local.name}-${local.suffix}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = var.tags
}

resource "azurerm_application_insights" "this" {
  name                = "appi-${local.name}-${local.suffix}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  workspace_id        = azurerm_log_analytics_workspace.this.id
  application_type    = "other"
  # When a central AMPLS exists, disable public ingestion so telemetry flows via PE
  internet_ingestion_enabled = !local.ampls_enabled
  internet_query_enabled     = true
  tags                       = var.tags
}

# -----------------------------------------------------------------------------
# Logs Ingestion – DCE + custom table + DCR for SKU availability history
# -----------------------------------------------------------------------------
resource "azurerm_monitor_data_collection_endpoint" "this" {
  name                = "dce-${local.name}-${local.suffix}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  # When AMPLS exists centrally, disable public ingestion so traffic flows via PE
  public_network_access_enabled = !local.ampls_enabled
  tags                          = var.tags
}

resource "azurerm_log_analytics_workspace_table_custom_log" "sku_availability" {
  workspace_id = azurerm_log_analytics_workspace.this.id
  name         = "SkuAvailability_CL"
  plan         = "Analytics"

  column {
    name = "TimeGenerated"
    type = "dateTime"
  }
  column {
    name = "SkuName"
    type = "string"
  }
  column {
    name = "Location"
    type = "string"
  }
  column {
    name = "Zone"
    type = "string"
  }
  column {
    name = "Available"
    type = "boolean"
  }
  column {
    name = "DesiredCount"
    type = "int"
  }
  column {
    name = "ErrorCode"
    type = "string"
  }
  column {
    name = "ErrorMessage"
    type = "string"
  }
  column {
    name = "CheckDurationSec"
    type = "real"
  }
  column {
    name = "StateChange"
    type = "string"
  }
}

resource "azurerm_monitor_data_collection_rule" "sku_availability" {
  name                        = "dcr-${local.name}-${local.suffix}"
  resource_group_name         = azurerm_resource_group.this.name
  location                    = azurerm_resource_group.this.location
  data_collection_endpoint_id = azurerm_monitor_data_collection_endpoint.this.id
  tags                        = var.tags

  destinations {
    log_analytics {
      workspace_resource_id = azurerm_log_analytics_workspace.this.id
      name                  = "la-destination"
    }
  }

  data_flow {
    streams       = ["Custom-SkuAvailability_CL"]
    destinations  = ["la-destination"]
    output_stream = "Custom-SkuAvailability_CL"
  }

  stream_declaration {
    stream_name = "Custom-SkuAvailability_CL"

    column {
      name = "TimeGenerated"
      type = "datetime"
    }
    column {
      name = "SkuName"
      type = "string"
    }
    column {
      name = "Location"
      type = "string"
    }
    column {
      name = "Zone"
      type = "string"
    }
    column {
      name = "Available"
      type = "boolean"
    }
    column {
      name = "DesiredCount"
      type = "int"
    }
    column {
      name = "ErrorCode"
      type = "string"
    }
    column {
      name = "ErrorMessage"
      type = "string"
    }
    column {
      name = "CheckDurationSec"
      type = "real"
    }
    column {
      name = "StateChange"
      type = "string"
    }
  }

  depends_on = [azurerm_log_analytics_workspace_table_custom_log.sku_availability]
}
