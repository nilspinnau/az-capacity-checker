# =============================================================================
# Test: Allowed IPs – top-level variable
# Validates that firewall allow-list is passed through to all PaaS resource
# firewalls (storage network rules, Event Grid inbound IP rules),
# independently of whether networking (VNet/PEs) is enabled.
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}

# ---------- With networking + allowed_ips ------------------------------------
variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  location        = "swedencentral"
  allowed_ips     = ["203.0.113.10", "198.51.100.0/24"]
  networking = {
    enabled = true
  }
}

run "allowed_ips_applied_to_storage" {
  command = plan

  assert {
    condition     = length(azurerm_storage_account_network_rules.this) == 1
    error_message = "Storage network rules should be created"
  }

  assert {
    condition     = length(azurerm_storage_account_network_rules.this[0].ip_rules) == 2
    error_message = "Storage network rules should contain 2 allowed IPs"
  }
}

run "allowed_ips_applied_to_eventgrid" {
  command = plan

  assert {
    condition     = azurerm_eventgrid_topic.this.public_network_access_enabled == true
    error_message = "Event Grid public access should be enabled when allowed_ips is set"
  }

  assert {
    condition     = length(azurerm_eventgrid_topic.this.inbound_ip_rule) == 2
    error_message = "Event Grid should have 2 inbound IP rules"
  }
}

run "allowed_ips_function_app_public" {
  command = plan

  assert {
    condition     = azurerm_function_app_flex_consumption.this.public_network_access_enabled == true
    error_message = "Function App public access should be enabled when allowed_ips is set"
  }
}

# ---------- With networking but NO allowed_ips → fully private ---------------
run "no_allowed_ips_disables_eventgrid_public_access" {
  command = plan

  variables {
    allowed_ips = []
    networking = {
      enabled = true
    }
  }

  assert {
    condition     = azurerm_eventgrid_topic.this.public_network_access_enabled == false
    error_message = "Event Grid public access should be disabled when allowed_ips is empty"
  }

  assert {
    condition     = azurerm_eventgrid_topic.this.inbound_ip_rule == null || length(azurerm_eventgrid_topic.this.inbound_ip_rule) == 0
    error_message = "Event Grid should have no inbound IP rules when allowed_ips is empty"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.public_network_access_enabled == false
    error_message = "Function App public access should be disabled when allowed_ips is empty"
  }
}

# ---------- WITHOUT networking, only allowed_ips (public + firewall) ----------
run "allowed_ips_without_networking_creates_storage_rules" {
  command = plan

  variables {
    allowed_ips = ["203.0.113.10"]
  }

  assert {
    condition     = length(azurerm_storage_account_network_rules.this) == 1
    error_message = "Storage network rules should be created even without networking"
  }

  assert {
    condition     = length(azurerm_storage_account_network_rules.this[0].ip_rules) == 1
    error_message = "Storage network rules should contain the allowed IP"
  }
}

run "allowed_ips_without_networking_enables_eventgrid_firewall" {
  command = plan

  variables {
    allowed_ips = ["203.0.113.10"]
  }

  assert {
    condition     = azurerm_eventgrid_topic.this.public_network_access_enabled == true
    error_message = "Event Grid public access should be enabled when allowed_ips is set"
  }

  assert {
    condition     = length(azurerm_eventgrid_topic.this.inbound_ip_rule) == 1
    error_message = "Event Grid should have 1 inbound IP rule"
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.this.public_network_access_enabled == true
    error_message = "Function App public access should be enabled when allowed_ips is set (no networking)"
  }
}
