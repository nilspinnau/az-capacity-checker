"""Shared fixtures for integration tests.

Integration tests require a deployed environment.  Run:

    terraform output -json > tests/integration/tf_output.json
    pytest tests/integration/ -v

The tests use Azure DefaultCredential, so make sure you are logged in
via `az login` or have appropriate service principal environment variables.

After the session completes, a finalizer submits a Log Analytics purge
request to remove any records tagged with the ``[INTEGRATION_TEST]`` marker
in the ErrorMessage column.
"""

import json
import logging
import os
import pytest
import requests
from azure.identity import DefaultAzureCredential


TF_OUTPUT_PATH = os.path.join(os.path.dirname(__file__), "tf_output.json")
logger = logging.getLogger(__name__)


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


def _purge_test_records(workspace_id: str, credential: DefaultAzureCredential):
    """Submit a Log Analytics purge request for records with the test marker."""
    from tests.integration.test_pipeline import TEST_MARKER

    url = (
        f"https://management.azure.com{workspace_id}"
        f"/purge?api-version=2020-08-01"
    )
    token = credential.get_token("https://management.azure.com/.default").token
    body = {
        "table": "SkuAvailability_CL",
        "filters": [
            {
                "column": "ErrorMessage",
                "operator": "==",
                "value": f"{TEST_MARKER}*",
            }
        ],
    }
    resp = requests.post(url, json=body, headers={"Authorization": f"Bearer {token}"})
    if resp.ok:
        op_id = resp.json().get("operationId", "unknown")
        logger.info("Purge request submitted: %s", op_id)
    else:
        logger.warning("Purge request failed (%s): %s", resp.status_code, resp.text)


@pytest.fixture(scope="session", autouse=True)
def _cleanup_test_data(tf_output, credential):
    """Session-scoped finalizer: purge integration-test records from Log Analytics."""
    yield
    workspace_id = tf_output.get("log_analytics_workspace_id")
    if workspace_id:
        logger.info("Purging integration test records from Log Analytics...")
        _purge_test_records(workspace_id, credential)
