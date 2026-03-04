# =============================================================================
# Test: Variable validations
# Validates that the input variable validations catch bad input.
# =============================================================================

mock_provider "azurerm" {}
mock_provider "random" {}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  location        = "swedencentral"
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
