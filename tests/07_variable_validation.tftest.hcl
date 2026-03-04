# =============================================================================
# Test: Variable validations
# Validates that the input variable validations catch bad input.
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}
mock_provider "null" {}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  location        = "swedencentral"
  sku_config_file = "sku_config.json"
}

# --- subscription_id validation ---

run "valid_subscription_id" {
  command = plan

  variables {
    subscription_id = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
  }

  # Plan should succeed with a valid UUID
}

run "invalid_subscription_id_rejected" {
  command = plan

  variables {
    subscription_id = "not-a-uuid"
  }

  expect_failures = [
    var.subscription_id,
  ]
}

# --- sku_config_file validation ---

run "valid_sku_config_file" {
  command = plan

  variables {
    sku_config_file = "examples/sku_config.json"
  }

  # Plan should succeed with a .json file
}

run "invalid_sku_config_file_rejected" {
  command = plan

  variables {
    sku_config_file = "config.yaml"
  }

  expect_failures = [
    var.sku_config_file,
  ]
}
