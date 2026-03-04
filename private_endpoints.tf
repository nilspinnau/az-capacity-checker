# -----------------------------------------------------------------------------
# Private DNS Zones – created only in decentral DNS mode (create_dns = true)
# When create_dns = false, a central hub / Azure Policy manages DNS zones and
# auto-registers A-records for private endpoints.
# -----------------------------------------------------------------------------
locals {
  # DNS zones needed for storage, function app, and event grid PEs
  private_dns_zones_base = local.networking_enabled ? {
    blob      = "privatelink.blob.core.windows.net"
    table     = "privatelink.table.core.windows.net"
    queue     = "privatelink.queue.core.windows.net"
    sites     = "privatelink.azurewebsites.net"
    eventgrid = "privatelink.eventgrid.azure.net"
  } : {}

  # Zones to create (empty when central DNS / policy handles it)
  private_dns_zones_to_create = local.create_dns ? local.private_dns_zones_base : {}
}

resource "azurerm_private_dns_zone" "this" {
  for_each = local.private_dns_zones_to_create

  name                = each.value
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags
}

# VNet links – only when we create DNS zones AND have a VNet ID to link to
# Note: private_dns_zones_to_create is already {} when networking is disabled,
# so no extra guard on local.vnet_id is needed.
resource "azurerm_private_dns_zone_virtual_network_link" "this" {
  for_each = local.private_dns_zones_to_create

  name                  = "dnslink-${local.name}-${local.suffix}-${each.key}"
  resource_group_name   = azurerm_resource_group.this.name
  private_dns_zone_name = azurerm_private_dns_zone.this[each.key].name
  virtual_network_id    = local.vnet_id
  registration_enabled  = false
  tags                  = var.tags
}

# -----------------------------------------------------------------------------
# Private Endpoints – Storage Account (blob, table, queue)
# -----------------------------------------------------------------------------
resource "azurerm_private_endpoint" "storage_blob" {
  count = local.networking_enabled ? 1 : 0

  name                = "pe-${azurerm_storage_account.this.name}-blob"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  subnet_id           = local.subnet_private_endpoints_id
  tags                = var.tags

  private_service_connection {
    name                           = "psc-blob"
    private_connection_resource_id = azurerm_storage_account.this.id
    subresource_names              = ["blob"]
    is_manual_connection           = false
  }

  dynamic "private_dns_zone_group" {
    for_each = local.create_dns ? [1] : []
    content {
      name                 = "dns-blob"
      private_dns_zone_ids = [azurerm_private_dns_zone.this["blob"].id]
    }
  }
}

resource "azurerm_private_endpoint" "storage_table" {
  count = local.networking_enabled ? 1 : 0

  name                = "pe-${azurerm_storage_account.this.name}-table"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  subnet_id           = local.subnet_private_endpoints_id
  tags                = var.tags

  private_service_connection {
    name                           = "psc-table"
    private_connection_resource_id = azurerm_storage_account.this.id
    subresource_names              = ["table"]
    is_manual_connection           = false
  }

  dynamic "private_dns_zone_group" {
    for_each = local.create_dns ? [1] : []
    content {
      name                 = "dns-table"
      private_dns_zone_ids = [azurerm_private_dns_zone.this["table"].id]
    }
  }
}

resource "azurerm_private_endpoint" "storage_queue" {
  count = local.networking_enabled ? 1 : 0

  name                = "pe-${azurerm_storage_account.this.name}-queue"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  subnet_id           = local.subnet_private_endpoints_id
  tags                = var.tags

  private_service_connection {
    name                           = "psc-queue"
    private_connection_resource_id = azurerm_storage_account.this.id
    subresource_names              = ["queue"]
    is_manual_connection           = false
  }

  dynamic "private_dns_zone_group" {
    for_each = local.create_dns ? [1] : []
    content {
      name                 = "dns-queue"
      private_dns_zone_ids = [azurerm_private_dns_zone.this["queue"].id]
    }
  }
}

# -----------------------------------------------------------------------------
# Private Endpoint – Function App
# -----------------------------------------------------------------------------
resource "azurerm_private_endpoint" "function_app" {
  count = local.networking_enabled ? 1 : 0

  name                = "pe-${azurerm_function_app_flex_consumption.this.name}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  subnet_id           = local.subnet_private_endpoints_id
  tags                = var.tags

  private_service_connection {
    name                           = "psc-func"
    private_connection_resource_id = azurerm_function_app_flex_consumption.this.id
    subresource_names              = ["sites"]
    is_manual_connection           = false
  }

  dynamic "private_dns_zone_group" {
    for_each = local.create_dns ? [1] : []
    content {
      name                 = "dns-sites"
      private_dns_zone_ids = [azurerm_private_dns_zone.this["sites"].id]
    }
  }
}

# -----------------------------------------------------------------------------
# Private Endpoint – Event Grid Topic
# -----------------------------------------------------------------------------
resource "azurerm_private_endpoint" "eventgrid" {
  count = local.networking_enabled ? 1 : 0

  name                = "pe-${azurerm_eventgrid_topic.this.name}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  subnet_id           = local.subnet_private_endpoints_id
  tags                = var.tags

  private_service_connection {
    name                           = "psc-egt"
    private_connection_resource_id = azurerm_eventgrid_topic.this.id
    subresource_names              = ["topic"]
    is_manual_connection           = false
  }

  dynamic "private_dns_zone_group" {
    for_each = local.create_dns ? [1] : []
    content {
      name                 = "dns-eventgrid"
      private_dns_zone_ids = [azurerm_private_dns_zone.this["eventgrid"].id]
    }
  }
}

