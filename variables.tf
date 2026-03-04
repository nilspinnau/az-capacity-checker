
variable "subscription_id" {
  description = "Azure subscription ID where all resources will be deployed"
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.subscription_id))
    error_message = "subscription_id must be a valid UUID."
  }
}

variable "location" {
  description = "Azure region where the monitoring infrastructure is deployed"
  type        = string
  default     = "germanywestcentral"
}

variable "resource_group_name" {
  description = "Name of the resource group"
  type        = string
  default     = "rg-sku-availability-alert"
}

variable "check_interval_cron" {
  description = "CRON expression for the SKU check interval (Azure Functions NCronTab format: {second} {minute} {hour} {day} {month} {day-of-week})"
  type        = string
  default     = "0 */5 * * * *" # Every 5 minutes
}

variable "sku_config_file" {
  description = "Path to a local JSON file containing the SKU availability checks. The file is uploaded to Azure Blob Storage and read by the Function App at runtime. See examples/sku_config.json for the expected format."
  type        = string
  default     = "sku_config.json"

  validation {
    condition     = can(regex("\\.json$", var.sku_config_file))
    error_message = "sku_config_file must be a .json file."
  }
}

variable "tags" {
  description = "Tags applied to all resources"
  type        = map(string)
  default     = {}
}

variable "allowed_ips" {
  description = "Public IPv4 addresses or CIDRs allowed through PaaS resource firewalls (storage account, Event Grid). Applied independently of the networking configuration – works even without VNet / private endpoints."
  type        = list(string)
  default     = []
}

# -----------------------------------------------------------------------------
# Networking – supports four modes (see description)
# -----------------------------------------------------------------------------
variable "networking" {
  description = <<-EOT
    Networking configuration.  Set `enabled = true` to deploy VNet integration
    and private endpoints.  Leave as `{}` (default) for public-only mode.

    When `enabled = true`, select one of three modes:

    1. **Standalone** – the module creates a VNet, subnets, DNS zones, and PEs:
       ```hcl
       networking = { enabled = true }                  # uses default CIDRs
       networking = {
         enabled                       = true
         vnet_address_space_cidr       = "10.1.0.0/24"
         subnet_function_app_cidr      = "10.1.0.0/26"
         subnet_private_endpoints_cidr = "10.1.0.64/26"
       }
       ```

    2. **BYO VNet** – provide an existing VNet ID; subnets are created inside it:
       ```hcl
       networking = {
         enabled                       = true
         vnet_id                       = "/subscriptions/.../virtualNetworks/my-hub-vnet"
         subnet_function_app_cidr      = "10.0.8.0/26"
         subnet_private_endpoints_cidr = "10.0.8.64/26"
       }
       ```

    3. **BYO Subnets** – provide existing subnet IDs (fully enterprise / hub-spoke):
       ```hcl
       networking = {
         enabled                     = true
         subnet_function_app_id      = "/subscriptions/.../subnets/snet-func"
         subnet_private_endpoints_id = "/subscriptions/.../subnets/snet-pe"
       }
       ```

    **Private DNS zones** – two strategies:

    - **Decentral (default)** – Set `create_private_dns_zones = true` (the default).
      The module creates private DNS zones for every PE and links them to the VNet.
    - **Central / Azure Policy** – Set `create_private_dns_zones = false`.
      DNS zones are managed by a central hub (e.g. via Azure Policy
      `DeployIfNotExists`).  The module creates PEs but omits DNS zone creation,
      VNet links, and `private_dns_zone_group` blocks so Policy can handle it.

    **AMPLS** – Set `enable_ampls = true` when a centrally managed Azure Monitor
    Private Link Scope already exists. This disables public ingestion on App
    Insights and DCE so telemetry flows through the existing AMPLS.  The module
    does NOT create the AMPLS itself.
  EOT
  type = object({
    # Enable VNet integration + private endpoints.
    # When false (default), only allowed_ips firewalls are applied.
    enabled = optional(bool, false)

    # BYO VNet – provide an existing VNet resource ID (subnets will be created
    # inside it using the subnet_function_app_cidr / subnet_private_endpoints_cidr CIDRs).
    vnet_id = optional(string)

    # BYO Subnets – provide existing subnet resource IDs.
    # When set, vnet_id and the CIDR fields are ignored.
    subnet_function_app_id      = optional(string)
    subnet_private_endpoints_id = optional(string)

    # Private DNS zones – set to false when a central hub / Azure Policy manages
    # DNS zone creation and A-record registration for private endpoints.
    create_private_dns_zones = optional(bool, true)

    # AMPLS – set to true when a centrally managed AMPLS already exists.
    # Disables public ingestion on App Insights and DCE.
    enable_ampls = optional(bool, false)

    # Standalone / BYO-VNet – address space and subnet CIDRs.
    # In standalone mode `vnet_address_space_cidr` sizes the new VNet.
    # In BYO-VNet mode only the subnet CIDRs are used.
    vnet_address_space_cidr       = optional(string, "10.1.0.0/24")
    subnet_function_app_cidr      = optional(string, "10.1.0.0/26")
    subnet_private_endpoints_cidr = optional(string, "10.1.0.64/26")
  })
  default  = {}
  nullable = false
}
