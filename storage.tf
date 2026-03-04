# -----------------------------------------------------------------------------
# Storage Account – function app runtime + SKU config blob + state table
# -----------------------------------------------------------------------------
resource "azurerm_storage_account" "this" {
  name                              = "${local.name}${local.suffix}"
  resource_group_name               = azurerm_resource_group.this.name
  location                          = azurerm_resource_group.this.location
  account_tier                      = "Standard"
  account_replication_type          = "LRS"
  shared_access_key_enabled         = false
  allow_nested_items_to_be_public   = false
  https_traffic_only_enabled        = true
  infrastructure_encryption_enabled = true
  local_user_enabled                = false
  default_to_oauth_authentication   = true
  # When private networking is enabled and no allowed_ips are set,
  # disable the public endpoint entirely – all access goes through PEs.
  # When allowed_ips are set, keep the public endpoint open; access
  # control is handled by azurerm_storage_account_network_rules.
  public_network_access_enabled = !local.networking_enabled || local.firewall_enabled
  tags                          = var.tags
}

resource "azurerm_storage_container" "config" {
  name               = "sku-config"
  storage_account_id = azurerm_storage_account.this.id
}

resource "azurerm_storage_container" "deployments" {
  name               = "function-releases"
  storage_account_id = azurerm_storage_account.this.id
}


