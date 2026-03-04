# =============================================================================
# Example: Event Grid consumer – Auto-act on SKU availability changes
# =============================================================================
# This is a standalone Terraform root module that subscribes to the Event Grid
# topic created by the SKU Availability Alert module and does something
# useful when a monitored SKU becomes available.
#
# MVP pattern: Event Grid → Storage Queue → Logic App (or Azure Function)
#
# Usage:
#   1. Deploy the main SKU Availability Alert module first.
#   2. Copy this folder, fill in the variables, and deploy:
#        cd examples/eventgrid_consumer
#        terraform init
#        terraform apply
# =============================================================================

terraform {
  required_version = ">= 1.5"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
}

provider "azurerm" {
  subscription_id                 = var.subscription_id
  resource_provider_registrations = "none"

  resource_providers_to_register = [
    "Microsoft.EventGrid",
    "Microsoft.Logic",
    "Microsoft.Storage",
  ]

  features {}
}

# -----------------------------------------------------------------------------
# Variables
# -----------------------------------------------------------------------------

variable "subscription_id" {
  description = "Azure subscription ID"
  type        = string
}

variable "eventgrid_topic_id" {
  description = "Resource ID of the Event Grid topic (from the main module output `eventgrid_topic_id`)"
  type        = string
}

variable "resource_group_name" {
  description = "Resource group name for the consumer resources"
  type        = string
  default     = "rg-sku-alert-consumer"
}

variable "location" {
  description = "Azure region"
  type        = string
  default     = "swedencentral"
}

variable "notification_url" {
  description = "Microsoft Teams Incoming Webhook URL (channel > Connectors > Incoming Webhook)"
  type        = string
}

variable "sku_filter" {
  description = "Optional list of SKU names to filter on (empty = all SKUs)"
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags to apply to all resources"
  type        = map(string)
  default     = {}
}

# -----------------------------------------------------------------------------
# Resource Group
# -----------------------------------------------------------------------------

resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = var.tags
}

# -----------------------------------------------------------------------------
# Event Grid Subscription → Logic App (HTTP webhook)
# -----------------------------------------------------------------------------
# This creates a Logic App that receives CloudEvents from Event Grid,
# filters for "available = true" events, and sends an email notification.
# -----------------------------------------------------------------------------

# Logic App Workflow – triggered by HTTP (Event Grid push)
resource "azurerm_logic_app_workflow" "sku_available" {
  name                = "logic-sku-available-notify"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags
}

# HTTP trigger that Event Grid will call
resource "azurerm_logic_app_trigger_http_request" "eventgrid" {
  name         = "on-sku-event"
  logic_app_id = azurerm_logic_app_workflow.sku_available.id

  schema = jsonencode({
    type = "object"
    properties = {
      id          = { type = "string" }
      source      = { type = "string" }
      specversion = { type = "string" }
      type        = { type = "string" }
      subject     = { type = "string" }
      time        = { type = "string" }
      data = {
        type = "object"
        properties = {
          sku_name      = { type = "string" }
          location      = { type = "string" }
          zone          = { type = "string" }
          desired_count = { type = "integer" }
          available     = { type = "boolean" }
          error_code    = { type = "string" }
          checked_at    = { type = "string" }
        }
      }
    }
  })
}

# Condition: only proceed if the SKU became available
resource "azurerm_logic_app_action_custom" "check_available" {
  name         = "check-if-available"
  logic_app_id = azurerm_logic_app_workflow.sku_available.id

  body = jsonencode({
    type = "If"
    expression = {
      and = [
        {
          equals = [
            "@triggerBody()?['data']?['available']",
            true
          ]
        }
      ]
    }
    actions = {
      "send-notification" = {
        type = "Http"
        inputs = {
          method = "POST"
          uri    = var.notification_url
          headers = {
            "Content-Type" = "application/json"
          }
          body = {
            type = "message"
            attachments = [
              {
                contentType = "application/vnd.microsoft.card.adaptive"
                contentUrl  = null
                content = {
                  "$schema" = "http://adaptivecards.io/schemas/adaptive-card.json"
                  type      = "AdaptiveCard"
                  version   = "1.4"
                  body = [
                    {
                      type   = "TextBlock"
                      size   = "Large"
                      weight = "Bolder"
                      text   = "SKU Availability Alert"
                      style  = "heading"
                      color  = "Good"
                    },
                    {
                      type = "FactSet"
                      facts = [
                        { title = "SKU", value = "@{triggerBody()?['data']?['sku_name']}" },
                        { title = "Location", value = "@{triggerBody()?['data']?['location']}" },
                        { title = "Zone", value = "@{triggerBody()?['data']?['zone']}" },
                        { title = "Status", value = "Available" },
                        { title = "Checked At", value = "@{triggerBody()?['data']?['checked_at']}" }
                      ]
                    },
                    {
                      type    = "TextBlock"
                      text    = "The SKU **@{triggerBody()?['data']?['sku_name']}** is now available in **@{triggerBody()?['data']?['location']}** (zone @{triggerBody()?['data']?['zone']}). You can now provision your resources."
                      wrap    = true
                      spacing = "Medium"
                    }
                  ]
                }
              }
            ]
          }
        }
      }
    }
    else = {
      actions = {}
    }
  })
}

# Event Grid subscription pointing to the Logic App HTTP trigger
resource "azurerm_eventgrid_event_subscription" "to_logic_app" {
  name  = "evtsub-sku-available-notify"
  scope = var.eventgrid_topic_id

  webhook_endpoint {
    url = azurerm_logic_app_trigger_http_request.eventgrid.callback_url
  }

  event_delivery_schema = "CloudEventSchemaV1_0"

  # Only deliver events where available == true (SKU became available)
  advanced_filter {
    bool_equals {
      key   = "data.available"
      value = true
    }
  }

  # Optional: filter to specific SKU names
  dynamic "advanced_filter" {
    for_each = length(var.sku_filter) > 0 ? [1] : []
    content {
      string_in {
        key    = "data.sku_name"
        values = var.sku_filter
      }
    }
  }
}

# -----------------------------------------------------------------------------
# Outputs
# -----------------------------------------------------------------------------

output "logic_app_name" {
  description = "Name of the Logic App that processes availability events"
  value       = azurerm_logic_app_workflow.sku_available.name
}

output "logic_app_callback_url" {
  description = "HTTP callback URL for the Logic App trigger (used by Event Grid)"
  value       = azurerm_logic_app_trigger_http_request.eventgrid.callback_url
  sensitive   = true
}

output "event_subscription_name" {
  description = "Name of the Event Grid subscription"
  value       = azurerm_eventgrid_event_subscription.to_logic_app.name
}
