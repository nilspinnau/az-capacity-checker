# -----------------------------------------------------------------------------
# Event Grid Subscriptions
# -----------------------------------------------------------------------------
# Add subscriptions here to route SKU availability events to consumers.
# The topic publishes CloudEvents v1.0 with:
#   type    = "SKU.Availability.Changed"
#   subject = "<sku_name>/<location>[/<zone>]"
#
# Examples for common destination types are shown below.
# Uncomment / duplicate as needed.
# -----------------------------------------------------------------------------

# ── Webhook (e.g. Logic App HTTP trigger, external API) ─────────────────────
# resource "azurerm_eventgrid_event_subscription" "webhook" {
#   name  = "evtsub-webhook"
#   scope = azurerm_eventgrid_topic.this.id
#
#   webhook_endpoint {
#     url = "https://your-endpoint.example.com/api/sku-event"
#   }
#
#   event_delivery_schema = "CloudEventSchemaV1_0"
# }

# ── Azure Service Bus Queue ─────────────────────────────────────────────────
# resource "azurerm_eventgrid_event_subscription" "servicebus_queue" {
#   name  = "evtsub-sbqueue"
#   scope = azurerm_eventgrid_topic.this.id
#
#   service_bus_queue_endpoint_id = azurerm_servicebus_queue.example.id
#
#   event_delivery_schema = "CloudEventSchemaV1_0"
# }

# ── Azure Service Bus Topic ─────────────────────────────────────────────────
# resource "azurerm_eventgrid_event_subscription" "servicebus_topic" {
#   name  = "evtsub-sbtopic"
#   scope = azurerm_eventgrid_topic.this.id
#
#   service_bus_topic_endpoint_id = azurerm_servicebus_topic.example.id
#
#   event_delivery_schema = "CloudEventSchemaV1_0"
# }

# ── Azure Storage Queue ─────────────────────────────────────────────────────
# resource "azurerm_eventgrid_event_subscription" "storage_queue" {
#   name  = "evtsub-storageq"
#   scope = azurerm_eventgrid_topic.this.id
#
#   storage_queue_endpoint {
#     storage_account_id = azurerm_storage_account.example.id
#     queue_name         = "sku-availability-events"
#   }
#
#   event_delivery_schema = "CloudEventSchemaV1_0"
# }

# ── Azure Function ──────────────────────────────────────────────────────────
# resource "azurerm_eventgrid_event_subscription" "function" {
#   name  = "evtsub-function"
#   scope = azurerm_eventgrid_topic.this.id
#
#   azure_function_endpoint {
#     function_id = "${azurerm_linux_function_app.consumer.id}/functions/HandleSkuEvent"
#   }
#
#   event_delivery_schema = "CloudEventSchemaV1_0"
# }

# ── Filters (can be added to any subscription above) ────────────────────────
# Use subject_filter or advanced_filter to route only specific SKUs/regions.
#
#   subject_filter {
#     subject_begins_with = "Standard_D16s_v5/westeurope"
#   }
#
#   advanced_filter {
#     string_contains {
#       key    = "data.sku_name"
#       values = ["Standard_D16s_v5", "Standard_E8s_v5"]
#     }
#   }
