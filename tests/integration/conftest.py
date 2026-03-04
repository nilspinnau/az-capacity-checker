"""Shared fixtures for integration tests.

Integration tests require a deployed environment.  Run:

    terraform output -json > tests/integration/tf_output.json
    pytest tests/integration/ -v

The tests use Azure DefaultCredential, so make sure you are logged in
via `az login` or have appropriate service principal environment variables.
"""

import json
import os
import pytest
from azure.identity import DefaultAzureCredential


TF_OUTPUT_PATH = os.path.join(os.path.dirname(__file__), "tf_output.json")


def _load_tf_output() -> dict:
    if not os.path.exists(TF_OUTPUT_PATH):
        pytest.skip(
            f"Terraform output not found at {TF_OUTPUT_PATH}. "
            "Run: terraform output -json > tests/integration/tf_output.json"
        )
    with open(TF_OUTPUT_PATH) as f:
        raw = json.load(f)
    # Terraform output -json wraps each value in {"value": ..., "type": ...}
    return {k: v["value"] for k, v in raw.items()}


@pytest.fixture(scope="session")
def tf_output() -> dict:
    return _load_tf_output()


@pytest.fixture(scope="session")
def credential() -> DefaultAzureCredential:
    return DefaultAzureCredential()
