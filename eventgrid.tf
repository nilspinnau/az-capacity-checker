# -----------------------------------------------------------------------------
# Event Grid Custom Topic – pub/sub for availability notifications
# -----------------------------------------------------------------------------
resource "azurerm_eventgrid_topic" "this" {
  name                = "egt-${local.name}-${local.suffix}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  input_schema        = "CloudEventSchemaV1_0"
  # Public access stays enabled when there is no networking OR when allowed IPs
  # are configured (so the firewall can let them through).  It is only disabled
  # when full VNet networking is active and no allowed IPs are given.
  public_network_access_enabled = !local.networking_enabled || local.firewall_enabled
  tags                          = var.tags

  dynamic "inbound_ip_rule" {
    for_each = local.allowed_ips
    content {
      ip_mask = inbound_ip_rule.value
      action  = "Allow"
    }
  }
}
