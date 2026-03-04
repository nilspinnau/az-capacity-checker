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
  # Keep public endpoint enabled; access control is handled by
  # azurerm_storage_account_network_rules (Deny + allowed_ips).
  # Setting this to false disables the public endpoint entirely,
  # breaking Terraform data-plane operations from outside the VNet.
  public_network_access_enabled = true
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

resource "azurerm_storage_blob" "sku_config" {
  name                   = "sku_config.json"
  storage_container_name = azurerm_storage_container.config.name
  storage_account_name   = azurerm_storage_account.this.name
  type                   = "Block"
  source                 = var.sku_config_file
  content_md5            = filemd5(var.sku_config_file)
  content_type           = "application/json"
}
