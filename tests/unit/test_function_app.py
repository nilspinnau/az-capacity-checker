"""Unit tests for the capacity_checker function app helper functions.

These tests mock all Azure SDK clients so they run without credentials or
network access.
"""

import json
import os
import sys
import time
import pytest
from unittest.mock import MagicMock, patch, PropertyMock
from datetime import datetime, timezone

# Ensure the capacity_checker package is importable
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "capacity_checker"))


# ---------------------------------------------------------------------------
# Fixtures – environment variables required by the module
# ---------------------------------------------------------------------------
ENV_VARS = {
    "STORAGE_ACCOUNT_NAME": "teststorage",
    "CONFIG_CONTAINER_NAME": "sku-config",
    "CONFIG_BLOB_NAME": "sku_config.json",
    "AZURE_SUBSCRIPTION_ID": "00000000-0000-0000-0000-000000000000",
    "CHECKS_RESOURCE_GROUP_NAME": "rg-checks",
    "EVENTGRID_TOPIC_ENDPOINT": "https://egt-test.westeurope-1.eventgrid.azure.net/api/events",
    "STATE_TABLE_NAME": "skuavailabilitystate",
    "DCE_ENDPOINT": "https://dce-test.westeurope-1.ingest.monitor.azure.com",
    "DCR_RULE_ID": "dcr-00000000-0000-0000-0000-000000000000",
    "DCR_STREAM": "Custom-SkuAvailability_CL",
    "AZURE_CLIENT_ID": "00000000-0000-0000-0000-111111111111",
    "SCHEDULE": "0 */5 * * * *",
}


@pytest.fixture(autouse=True)
def _set_env(monkeypatch):
    """Inject required env vars for every test in this module."""
    for k, v in ENV_VARS.items():
        monkeypatch.setenv(k, v)


@pytest.fixture
def _reload_module():
    """Force-reload the function_app module so it picks up patched env vars."""
    mod_name = "function_app"
    if mod_name in sys.modules:
        del sys.modules[mod_name]
    import function_app
    return function_app


# ---------------------------------------------------------------------------
# CRG / CR naming helpers
# ---------------------------------------------------------------------------
class TestNamingHelpers:
    @pytest.mark.unit
    def test_crg_name_zonal(self, _reload_module):
        fa = _reload_module
        assert fa._crg_name("eastus", "1") == "crg-skucheck-eastus-zonal"

    @pytest.mark.unit
    def test_crg_name_regional(self, _reload_module):
        fa = _reload_module
        assert fa._crg_name("eastus", "") == "crg-skucheck-eastus-regional"

    @pytest.mark.unit
    def test_cr_name_unique_zonal(self, _reload_module):
        fa = _reload_module
        name = fa._cr_name_unique("Standard_D4s_v5", "2")
        assert name == "cr-standard-d4s-v5-z2"

    @pytest.mark.unit
    def test_cr_name_unique_regional(self, _reload_module):
        fa = _reload_module
        name = fa._cr_name_unique("Standard_D4s_v5", "")
        assert name == "cr-standard-d4s-v5"


# ---------------------------------------------------------------------------
# State management
# ---------------------------------------------------------------------------
class TestStateManagement:
    @pytest.mark.unit
    def test_get_previous_state_returns_none_on_missing(self, _reload_module):
        fa = _reload_module
        table = MagicMock()
        table.get_entity.side_effect = Exception("Not found")
        assert fa.get_previous_state(table, "key") is None

    @pytest.mark.unit
    def test_get_previous_state_returns_value(self, _reload_module):
        fa = _reload_module
        table = MagicMock()
        table.get_entity.return_value = {"available": True}
        assert fa.get_previous_state(table, "key") is True

    @pytest.mark.unit
    def test_upsert_state_calls_table(self, _reload_module):
        fa = _reload_module
        table = MagicMock()
        fa.upsert_state(table, "key", True, "ok")
        table.upsert_entity.assert_called_once()
        entity = table.upsert_entity.call_args[0][0]
        assert entity["PartitionKey"] == "sku"
        assert entity["RowKey"] == "key"
        assert entity["available"] is True


# ---------------------------------------------------------------------------
# State change detection
# ---------------------------------------------------------------------------
class TestStateChangeDetection:
    """Verify the state-change logic from the main function."""

    @staticmethod
    def _compute_state_change(prev, is_available):
        """Replicate the inline state-change logic from sku_availability_check."""
        if prev is None:
            return "initial"
        elif is_available and prev is not True:
            return "became_available"
        elif not is_available and prev is True:
            return "became_unavailable"
        else:
            return "no_change"

    @pytest.mark.unit
    @pytest.mark.parametrize(
        "prev,available,expected",
        [
            (None, True, "initial"),
            (None, False, "initial"),
            (True, True, "no_change"),
            (False, False, "no_change"),
            (False, True, "became_available"),
            (True, False, "became_unavailable"),
        ],
    )
    def test_state_transitions(self, prev, available, expected):
        assert self._compute_state_change(prev, available) == expected


# ---------------------------------------------------------------------------
# Event building
# ---------------------------------------------------------------------------
class TestEventBuilding:
    @pytest.mark.unit
    def test_cloud_event_has_correct_type(self, _reload_module):
        from azure.core.messaging import CloudEvent

        ev = CloudEvent(
            source="/subscriptions/test/skucheck",
            type="SKU.Availability.Changed",
            subject="Standard_D4s_v5/eastus/1",
            data={"sku_name": "Standard_D4s_v5", "available": True},
        )
        assert ev.type == "SKU.Availability.Changed"
        assert ev.source == "/subscriptions/test/skucheck"

    @pytest.mark.unit
    def test_publish_event_skips_empty_list(self, _reload_module):
        fa = _reload_module
        cred = MagicMock()
        # Should not raise
        fa.publish_event(cred, [])


# ---------------------------------------------------------------------------
# Log entry format
# ---------------------------------------------------------------------------
class TestLogEntryFormat:
    @pytest.mark.unit
    def test_log_entry_has_all_required_columns(self):
        """Verify the log entry dict matches the DCR schema."""
        required_columns = {
            "TimeGenerated", "SkuName", "Location", "Zone",
            "Available", "DesiredCount", "ErrorCode", "ErrorMessage",
            "CheckDurationSec", "StateChange",
        }
        entry = {
            "TimeGenerated": datetime.now(timezone.utc).isoformat(),
            "SkuName": "Standard_D4s_v5",
            "Location": "eastus",
            "Zone": "1",
            "Available": True,
            "DesiredCount": 1,
            "ErrorCode": "",
            "ErrorMessage": "",
            "CheckDurationSec": 1.23,
            "StateChange": "initial",
        }
        assert set(entry.keys()) == required_columns


# ---------------------------------------------------------------------------
# Config loading
# ---------------------------------------------------------------------------
class TestConfigLoading:
    @pytest.mark.unit
    def test_load_sku_config_parses_blob(self, _reload_module):
        fa = _reload_module
        sample = {"skus": [{"sku_name": "Standard_D4s_v5", "location": "eastus"}]}

        mock_blob_data = MagicMock()
        mock_blob_data.readall.return_value = json.dumps(sample).encode()

        mock_blob_client = MagicMock()
        mock_blob_client.download_blob.return_value = mock_blob_data

        mock_service = MagicMock()
        mock_service.get_blob_client.return_value = mock_blob_client

        with patch("function_app.BlobServiceClient", return_value=mock_service):
            result = fa.load_sku_config(MagicMock())

        assert len(result) == 1
        assert result[0]["sku_name"] == "Standard_D4s_v5"

    @pytest.mark.unit
    def test_load_sku_config_returns_empty_on_no_skus(self, _reload_module):
        fa = _reload_module
        sample = {"skus": []}

        mock_blob_data = MagicMock()
        mock_blob_data.readall.return_value = json.dumps(sample).encode()

        mock_blob_client = MagicMock()
        mock_blob_client.download_blob.return_value = mock_blob_data

        mock_service = MagicMock()
        mock_service.get_blob_client.return_value = mock_blob_client

        with patch("function_app.BlobServiceClient", return_value=mock_service):
            result = fa.load_sku_config(MagicMock())

        assert result == []
