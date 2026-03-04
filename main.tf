# -----------------------------------------------------------------------------
# Naming
# -----------------------------------------------------------------------------
resource "random_id" "suffix" {
  byte_length = 4
}

resource "random_uuid" "workbook" {}

locals {
  suffix = random_id.suffix.hex
  name   = "skucheck"
}

data "azurerm_client_config" "current" {}

locals {
  networking_enabled = var.networking.enabled
  ampls_enabled      = local.networking_enabled && var.networking.enable_ampls

  # Firewall allow-list – works independently of networking
  allowed_ips      = var.allowed_ips
  firewall_enabled = length(local.allowed_ips) > 0

  # --- Networking mode flags ---------------------------------------------------
  # BYO Subnets: user provides fully pre-created subnet IDs → nothing to create
  byo_subnets = local.networking_enabled && var.networking.subnet_function_app_id != null

  # BYO VNet: user provides a VNet ID; we create subnets inside it
  byo_vnet = local.networking_enabled && !local.byo_subnets && var.networking.vnet_id != null

  # Standalone: create everything (VNet + subnets)
  create_vnet = local.networking_enabled && !local.byo_subnets && !local.byo_vnet

  # Create subnets when we're not given pre-existing ones (standalone + byo_vnet)
  create_subnets = local.networking_enabled && !local.byo_subnets

  # Private DNS: create decentral zones (true) or rely on central hub / Azure Policy (false)
  create_dns = local.networking_enabled && var.networking.create_private_dns_zones

  # --- Parse BYO VNet resource ID to extract name + RG for subnet creation -----
  _byo_vnet_parts = local.byo_vnet ? split("/", var.networking.vnet_id) : []
  _byo_vnet_rg    = local.byo_vnet ? local._byo_vnet_parts[4] : null
  _byo_vnet_name  = local.byo_vnet ? local._byo_vnet_parts[8] : null

  # --- Resolved identifiers (used everywhere else) ----------------------------
  subnet_function_app_id = (
    local.byo_subnets ? var.networking.subnet_function_app_id :
    local.create_subnets ? azurerm_subnet.function_app[0].id :
    null
  )
  subnet_private_endpoints_id = (
    local.byo_subnets ? var.networking.subnet_private_endpoints_id :
    local.create_subnets ? azurerm_subnet.private_endpoints[0].id :
    null
  )

  # VNet ID – needed for DNS-zone ↔ VNet links
  vnet_id = (
    local.create_vnet ? azurerm_virtual_network.this[0].id :
    local.byo_vnet ? var.networking.vnet_id :
    # BYO subnets – derive VNet ID from the subnet ID
    local.byo_subnets ? join("/", slice(split("/", var.networking.subnet_function_app_id), 0, 9)) :
    null
  )
}

# -----------------------------------------------------------------------------
# Resource Groups
# -----------------------------------------------------------------------------
resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = var.tags
}

# Dedicated RG for temporary capacity reservations used as availability probes.
# Resources inside are created/deleted by the Function App at runtime.
resource "azurerm_resource_group" "checks" {
  name     = "${var.resource_group_name}-checks"
  location = var.location
  tags     = var.tags
}
