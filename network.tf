# -----------------------------------------------------------------------------
# Virtual Network (standalone mode only)
# -----------------------------------------------------------------------------
resource "azurerm_virtual_network" "this" {
  count = local.create_vnet ? 1 : 0

  name                = "vnet-${local.name}-${local.suffix}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  address_space       = [var.networking.vnet_address_space_cidr]
  tags                = var.tags
}

# -----------------------------------------------------------------------------
# Subnets (standalone + BYO VNet modes – skipped when BYO subnet IDs provided)
# -----------------------------------------------------------------------------

# Subnet for Function App VNet integration (outbound)
resource "azurerm_subnet" "function_app" {
  count = local.create_subnets ? 1 : 0

  name                            = "snet-func"
  resource_group_name             = local.create_vnet ? azurerm_resource_group.this.name : local._byo_vnet_rg
  virtual_network_name            = local.create_vnet ? azurerm_virtual_network.this[0].name : local._byo_vnet_name
  address_prefixes                = [var.networking.subnet_function_app_cidr]
  default_outbound_access_enabled = false

  delegation {
    name = "func-delegation"

    service_delegation {
      name = "Microsoft.App/environments"
      actions = [
        "Microsoft.Network/virtualNetworks/subnets/join/action",
      ]
    }
  }

}

# Subnet for private endpoints
resource "azurerm_subnet" "private_endpoints" {
  count = local.create_subnets ? 1 : 0

  name                            = "snet-pe"
  resource_group_name             = local.create_vnet ? azurerm_resource_group.this.name : local._byo_vnet_rg
  virtual_network_name            = local.create_vnet ? azurerm_virtual_network.this[0].name : local._byo_vnet_name
  address_prefixes                = [var.networking.subnet_private_endpoints_cidr]
  default_outbound_access_enabled = false
}

# -----------------------------------------------------------------------------
# Storage Account – network rules (firewall allow-list)
# Created only when allowed_ips contains entries, because with private
# networking alone the public endpoint is disabled entirely
# (public_network_access_enabled = false on the storage account).
# Bypass "AzureServices" allows the Function App platform to access storage
# even through the firewall.
# -----------------------------------------------------------------------------
resource "azurerm_storage_account_network_rules" "this" {
  count = local.firewall_enabled ? 1 : 0

  storage_account_id         = azurerm_storage_account.this.id
  default_action             = "Deny"
  bypass                     = ["AzureServices"]
  ip_rules                   = local.allowed_ips
  virtual_network_subnet_ids = []

  depends_on = [
    azurerm_private_endpoint.storage_blob,
    azurerm_private_endpoint.storage_table,
    azurerm_private_endpoint.storage_queue,
  ]
}
