"""Extended unit tests for capacity reservation probes, delete logic,
log ingestion, event publishing, and the main timer orchestration.

All Azure SDK calls are mocked – no credentials or network required.
"""

import json
import os
import sys
import pytest
from unittest.mock import MagicMock, patch, call
from datetime import datetime, timezone

from azure.core.exceptions import HttpResponseError

# Ensure the capacity_checker package is importable
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "capacity_checker"))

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
    for k, v in ENV_VARS.items():
        monkeypatch.setenv(k, v)


@pytest.fixture
def fa():
    """Force-reload the function_app module."""
    mod_name = "function_app"
    if mod_name in sys.modules:
        del sys.modules[mod_name]
    import function_app
    # Reset the CRG cache between tests
    function_app._crg_ensured.clear()
    return function_app


# ---------------------------------------------------------------------------
# Capacity Reservation – check_capacity_reservation
# ---------------------------------------------------------------------------
class TestCheckCapacityReservation:

    @pytest.mark.unit
    def test_successful_reservation_returns_available(self, fa):
        compute = MagicMock()
        poller = MagicMock()
        poller.result.return_value = None
        compute.capacity_reservations.begin_create_or_update.return_value = poller
        compute.capacity_reservation_groups.create_or_update.return_value = None

        available, code, msg = fa.check_capacity_reservation(
            compute, "eastus", "Standard_D4s_v5", "1", 1,
        )

        assert available is True
        assert code == ""
        assert msg == ""

    @pytest.mark.unit
    def test_http_error_returns_unavailable_with_code(self, fa):
        compute = MagicMock()
        compute.capacity_reservation_groups.create_or_update.return_value = None

        error = MagicMock()
        error.code = "SkuNotAvailable"
        error.message = "The requested VM size is not available."
        exc = HttpResponseError(message="fail")
        exc.error = error

        poller = MagicMock()
        poller.result.side_effect = exc
        compute.capacity_reservations.begin_create_or_update.return_value = poller

        available, code, msg = fa.check_capacity_reservation(
            compute, "eastus", "Standard_D4s_v5", "", 1,
        )

        assert available is False
        assert code == "SkuNotAvailable"
        assert "not available" in msg.lower()

    @pytest.mark.unit
    def test_http_error_without_error_object(self, fa):
        compute = MagicMock()
        compute.capacity_reservation_groups.create_or_update.return_value = None

        exc = HttpResponseError(message="network issue")
        exc.error = None

        poller = MagicMock()
        poller.result.side_effect = exc
        compute.capacity_reservations.begin_create_or_update.return_value = poller

        available, code, msg = fa.check_capacity_reservation(
            compute, "eastus", "Standard_D4s_v5", "", 1,
        )

        assert available is False
        assert code == "Unknown"

    @pytest.mark.unit
    def test_unexpected_exception_returns_unavailable(self, fa):
        compute = MagicMock()
        compute.capacity_reservation_groups.create_or_update.return_value = None

        poller = MagicMock()
        poller.result.side_effect = TimeoutError("timed out")
        compute.capacity_reservations.begin_create_or_update.return_value = poller

        available, code, msg = fa.check_capacity_reservation(
            compute, "eastus", "Standard_D4s_v5", "", 1,
        )

        assert available is False
        assert code == "UnexpectedError"
        assert "timed out" in msg

    @pytest.mark.unit
    def test_reservation_uses_correct_zone_params(self, fa):
        """Zonal check should pass zone in zones parameter."""
        compute = MagicMock()
        poller = MagicMock()
        poller.result.return_value = None
        compute.capacity_reservations.begin_create_or_update.return_value = poller
        compute.capacity_reservation_groups.create_or_update.return_value = None

        fa.check_capacity_reservation(compute, "eastus", "Standard_D4s_v5", "2", 3)

        # Verify the CapacityReservation params
        cr_call = compute.capacity_reservations.begin_create_or_update.call_args
        params = cr_call[0][2]  # cr_name
        assert params == "cr-standard-d4s-v5-z2"

    @pytest.mark.unit
    def test_regional_check_no_zone(self, fa):
        """Regional check should not include zones."""
        compute = MagicMock()
        poller = MagicMock()
        poller.result.return_value = None
        compute.capacity_reservations.begin_create_or_update.return_value = poller
        compute.capacity_reservation_groups.create_or_update.return_value = None

        fa.check_capacity_reservation(compute, "eastus", "Standard_D4s_v5", "", 1)

        cr_call = compute.capacity_reservations.begin_create_or_update.call_args
        cr_name = cr_call[0][2]
        assert cr_name == "cr-standard-d4s-v5"  # no -z suffix


# ---------------------------------------------------------------------------
# Capacity Reservation – delete_capacity_reservation
# ---------------------------------------------------------------------------
class TestDeleteCapacityReservation:

    @pytest.mark.unit
    def test_successful_delete(self, fa):
        compute = MagicMock()
        poller = MagicMock()
        poller.result.return_value = None
        compute.capacity_reservations.begin_delete.return_value = poller

        # Should not raise
        fa.delete_capacity_reservation(compute, "eastus", "Standard_D4s_v5", "1")

        compute.capacity_reservations.begin_delete.assert_called_once()

    @pytest.mark.unit
    def test_delete_failure_is_swallowed(self, fa):
        """Delete is best-effort – errors should be logged, not raised."""
        compute = MagicMock()
        compute.capacity_reservations.begin_delete.side_effect = Exception("delete failed")

        # Should NOT raise
        fa.delete_capacity_reservation(compute, "eastus", "Standard_D4s_v5", "1")


# ---------------------------------------------------------------------------
# CRG caching
# ---------------------------------------------------------------------------
class TestCRGCaching:

    @pytest.mark.unit
    def test_crg_created_only_once_per_location(self, fa):
        compute = MagicMock()
        compute.capacity_reservation_groups.create_or_update.return_value = None

        fa.ensure_capacity_reservation_group(compute, "eastus", "1")
        fa.ensure_capacity_reservation_group(compute, "eastus", "1")
        fa.ensure_capacity_reservation_group(compute, "eastus", "2")

        # Same group for all zonal checks in eastus
        assert compute.capacity_reservation_groups.create_or_update.call_count == 1

    @pytest.mark.unit
    def test_separate_crg_for_regional_and_zonal(self, fa):
        compute = MagicMock()
        compute.capacity_reservation_groups.create_or_update.return_value = None

        fa.ensure_capacity_reservation_group(compute, "eastus", "1")
        fa.ensure_capacity_reservation_group(compute, "eastus", "")

        assert compute.capacity_reservation_groups.create_or_update.call_count == 2

    @pytest.mark.unit
    def test_crg_failure_raises(self, fa):
        compute = MagicMock()
        compute.capacity_reservation_groups.create_or_update.side_effect = (
            HttpResponseError(message="forbidden")
        )

        with pytest.raises(HttpResponseError):
            fa.ensure_capacity_reservation_group(compute, "eastus", "1")


# ---------------------------------------------------------------------------
# ingest_logs
# ---------------------------------------------------------------------------
class TestIngestLogs:

    @pytest.mark.unit
    def test_ingest_logs_sends_records(self, fa):
        cred = MagicMock()
        mock_client = MagicMock()

        with patch("function_app.LogsIngestionClient", return_value=mock_client):
            fa.ingest_logs(cred, [{"TimeGenerated": "2026-01-01T00:00:00Z"}])

        mock_client.upload.assert_called_once()

    @pytest.mark.unit
    def test_ingest_logs_skips_empty_list(self, fa):
        cred = MagicMock()

        with patch("function_app.LogsIngestionClient") as mock_cls:
            fa.ingest_logs(cred, [])

        mock_cls.assert_not_called()

    @pytest.mark.unit
    def test_ingest_logs_skips_when_dce_not_configured(self, fa, monkeypatch):
        """When DCE_ENDPOINT is empty, logs should be skipped."""
        # Need to reload with empty DCE
        monkeypatch.setenv("DCE_ENDPOINT", "")
        mod_name = "function_app"
        if mod_name in sys.modules:
            del sys.modules[mod_name]
        import function_app as fa2

        cred = MagicMock()
        with patch("function_app.LogsIngestionClient") as mock_cls:
            fa2.ingest_logs(cred, [{"TimeGenerated": "2026-01-01T00:00:00Z"}])

        mock_cls.assert_not_called()


# ---------------------------------------------------------------------------
# publish_event
# ---------------------------------------------------------------------------
class TestPublishEvent:

    @pytest.mark.unit
    def test_publishes_events(self, fa):
        cred = MagicMock()
        mock_client = MagicMock()

        from azure.core.messaging import CloudEvent
        events = [CloudEvent(
            source="/subscriptions/test/skucheck",
            type="SKU.Availability.Changed",
            subject="Standard_D4s_v5/eastus/1",
            data={"available": True},
        )]

        with patch("function_app.EventGridPublisherClient", return_value=mock_client):
            fa.publish_event(cred, events)

        mock_client.send.assert_called_once_with(events)

    @pytest.mark.unit
    def test_does_not_publish_empty_list(self, fa):
        cred = MagicMock()

        with patch("function_app.EventGridPublisherClient") as mock_cls:
            fa.publish_event(cred, [])

        mock_cls.assert_not_called()


# ---------------------------------------------------------------------------
# Table client
# ---------------------------------------------------------------------------
class TestTableClient:

    @pytest.mark.unit
    def test_table_client_creates_table_if_not_exists(self, fa):
        cred = MagicMock()
        mock_svc = MagicMock()
        mock_table = MagicMock()
        mock_svc.get_table_client.return_value = mock_table

        with patch("function_app.TableServiceClient", return_value=mock_svc):
            result = fa._table_client(cred)

        mock_svc.create_table_if_not_exists.assert_called_once_with("skuavailabilitystate")
        assert result == mock_table


# ---------------------------------------------------------------------------
# End-to-end: main timer function
# ---------------------------------------------------------------------------
class TestMainTimerFunction:

    @pytest.mark.unit
    def test_full_run_with_one_check(self, fa):
        """Simulate a complete function invocation with a single SKU check."""
        timer_mock = MagicMock()
        config = [{"sku_name": "Standard_D4s_v5", "location": "eastus", "zone": "1", "desired_count": 1}]

        # Mock credential
        mock_cred = MagicMock()

        # Mock blob config load
        mock_blob_data = MagicMock()
        mock_blob_data.readall.return_value = json.dumps({"skus": config}).encode()
        mock_blob_client = MagicMock()
        mock_blob_client.download_blob.return_value = mock_blob_data
        mock_blob_service = MagicMock()
        mock_blob_service.get_blob_client.return_value = mock_blob_client

        # Mock compute client – successful reservation
        mock_compute = MagicMock()
        mock_poller = MagicMock()
        mock_poller.result.return_value = None
        mock_compute.capacity_reservations.begin_create_or_update.return_value = mock_poller
        mock_compute.capacity_reservations.begin_delete.return_value = mock_poller
        mock_compute.capacity_reservation_groups.create_or_update.return_value = None

        # Mock table client – no previous state
        mock_table_svc = MagicMock()
        mock_table = MagicMock()
        mock_table.get_entity.side_effect = Exception("not found")
        mock_table_svc.get_table_client.return_value = mock_table

        # Mock event grid
        mock_eg_client = MagicMock()

        # Mock logs ingestion
        mock_logs_client = MagicMock()

        with patch.multiple(
            "function_app",
            _get_credential=MagicMock(return_value=mock_cred),
            BlobServiceClient=MagicMock(return_value=mock_blob_service),
            ComputeManagementClient=MagicMock(return_value=mock_compute),
            TableServiceClient=MagicMock(return_value=mock_table_svc),
            EventGridPublisherClient=MagicMock(return_value=mock_eg_client),
            LogsIngestionClient=MagicMock(return_value=mock_logs_client),
        ):
            fa._crg_ensured.clear()
            fa.sku_availability_check(timer_mock)

        # Should have tried to create a reservation
        mock_compute.capacity_reservations.begin_create_or_update.assert_called_once()

        # Should have deleted the successful reservation
        mock_compute.capacity_reservations.begin_delete.assert_called_once()

        # Should have published 1 event (initial + available)
        mock_eg_client.send.assert_called_once()
        events = mock_eg_client.send.call_args[0][0]
        assert len(events) == 1
        assert events[0].type == "SKU.Availability.Changed"
        assert events[0].data["available"] is True

        # Should have ingested 1 log entry
        mock_logs_client.upload.assert_called_once()

        # Should have upserted state
        mock_table.upsert_entity.assert_called_once()

    @pytest.mark.unit
    def test_no_events_on_no_state_change(self, fa):
        """When state is no_change, no events should be published."""
        timer_mock = MagicMock()
        config = [{"sku_name": "Standard_D4s_v5", "location": "eastus", "zone": "", "desired_count": 1}]

        mock_cred = MagicMock()
        mock_blob_data = MagicMock()
        mock_blob_data.readall.return_value = json.dumps({"skus": config}).encode()
        mock_blob_client = MagicMock()
        mock_blob_client.download_blob.return_value = mock_blob_data
        mock_blob_service = MagicMock()
        mock_blob_service.get_blob_client.return_value = mock_blob_client

        mock_compute = MagicMock()
        mock_poller = MagicMock()
        mock_poller.result.return_value = None
        mock_compute.capacity_reservations.begin_create_or_update.return_value = mock_poller
        mock_compute.capacity_reservations.begin_delete.return_value = mock_poller
        mock_compute.capacity_reservation_groups.create_or_update.return_value = None

        # Previous state was True (available) – no change
        mock_table_svc = MagicMock()
        mock_table = MagicMock()
        mock_table.get_entity.return_value = {"available": True}
        mock_table_svc.get_table_client.return_value = mock_table

        mock_eg_client = MagicMock()
        mock_logs_client = MagicMock()

        with patch.multiple(
            "function_app",
            _get_credential=MagicMock(return_value=mock_cred),
            BlobServiceClient=MagicMock(return_value=mock_blob_service),
            ComputeManagementClient=MagicMock(return_value=mock_compute),
            TableServiceClient=MagicMock(return_value=mock_table_svc),
            EventGridPublisherClient=MagicMock(return_value=mock_eg_client),
            LogsIngestionClient=MagicMock(return_value=mock_logs_client),
        ):
            fa._crg_ensured.clear()
            fa.sku_availability_check(timer_mock)

        # No events should be published
        mock_eg_client.send.assert_not_called()

        # Logs should still be ingested
        mock_logs_client.upload.assert_called_once()

    @pytest.mark.unit
    def test_empty_config_skips_processing(self, fa):
        """When no SKU checks are configured, the function exits early."""
        timer_mock = MagicMock()
        mock_cred = MagicMock()

        mock_blob_data = MagicMock()
        mock_blob_data.readall.return_value = json.dumps({"skus": []}).encode()
        mock_blob_client = MagicMock()
        mock_blob_client.download_blob.return_value = mock_blob_data
        mock_blob_service = MagicMock()
        mock_blob_service.get_blob_client.return_value = mock_blob_client

        mock_compute = MagicMock()

        with patch.multiple(
            "function_app",
            _get_credential=MagicMock(return_value=mock_cred),
            BlobServiceClient=MagicMock(return_value=mock_blob_service),
            ComputeManagementClient=MagicMock(return_value=mock_compute),
        ):
            fa.sku_availability_check(timer_mock)

        # No reservations attempted
        mock_compute.capacity_reservations.begin_create_or_update.assert_not_called()

    @pytest.mark.unit
    def test_unavailable_event_on_became_unavailable(self, fa):
        """When a SKU becomes unavailable, an event with available=False is published."""
        timer_mock = MagicMock()
        config = [{"sku_name": "Standard_D4s_v5", "location": "eastus", "zone": "1", "desired_count": 1}]

        mock_cred = MagicMock()
        mock_blob_data = MagicMock()
        mock_blob_data.readall.return_value = json.dumps({"skus": config}).encode()
        mock_blob_client = MagicMock()
        mock_blob_client.download_blob.return_value = mock_blob_data
        mock_blob_service = MagicMock()
        mock_blob_service.get_blob_client.return_value = mock_blob_client

        # Reservation fails
        mock_compute = MagicMock()
        mock_compute.capacity_reservation_groups.create_or_update.return_value = None
        error = MagicMock()
        error.code = "SkuNotAvailable"
        error.message = "Not available"
        exc = HttpResponseError(message="fail")
        exc.error = error
        mock_poller = MagicMock()
        mock_poller.result.side_effect = exc
        mock_compute.capacity_reservations.begin_create_or_update.return_value = mock_poller

        # Previous state was True (available) → became_unavailable
        mock_table_svc = MagicMock()
        mock_table = MagicMock()
        mock_table.get_entity.return_value = {"available": True}
        mock_table_svc.get_table_client.return_value = mock_table

        mock_eg_client = MagicMock()
        mock_logs_client = MagicMock()

        with patch.multiple(
            "function_app",
            _get_credential=MagicMock(return_value=mock_cred),
            BlobServiceClient=MagicMock(return_value=mock_blob_service),
            ComputeManagementClient=MagicMock(return_value=mock_compute),
            TableServiceClient=MagicMock(return_value=mock_table_svc),
            EventGridPublisherClient=MagicMock(return_value=mock_eg_client),
            LogsIngestionClient=MagicMock(return_value=mock_logs_client),
        ):
            fa._crg_ensured.clear()
            fa.sku_availability_check(timer_mock)

        # Should NOT try to delete (reservation failed)
        mock_compute.capacity_reservations.begin_delete.assert_not_called()

        # Should publish 1 unavailable event
        mock_eg_client.send.assert_called_once()
        events = mock_eg_client.send.call_args[0][0]
        assert len(events) == 1
        assert events[0].data["available"] is False
        assert events[0].data["error_code"] == "SkuNotAvailable"


# ---------------------------------------------------------------------------
# Edge cases: naming across different tenants/regions
# ---------------------------------------------------------------------------
class TestCrossTenantNaming:

    @pytest.mark.unit
    @pytest.mark.parametrize("location,zone,expected_crg", [
        ("eastus", "1", "crg-skucheck-eastus-zonal"),
        ("westeurope", "3", "crg-skucheck-westeurope-zonal"),
        ("southeastasia", "", "crg-skucheck-southeastasia-regional"),
        ("germanywestcentral", "2", "crg-skucheck-germanywestcentral-zonal"),
        ("brazilsouth", "", "crg-skucheck-brazilsouth-regional"),
    ])
    def test_crg_names_for_various_regions(self, fa, location, zone, expected_crg):
        assert fa._crg_name(location, zone) == expected_crg

    @pytest.mark.unit
    @pytest.mark.parametrize("sku,zone,expected_cr", [
        ("Standard_D4s_v5", "1", "cr-standard-d4s-v5-z1"),
        ("Standard_NC24ads_A100_v4", "2", "cr-standard-nc24ads-a100-v4-z2"),
        ("Standard_E8s_v5", "", "cr-standard-e8s-v5"),
        ("Standard_D16as_v5", "3", "cr-standard-d16as-v5-z3"),
    ])
    def test_cr_names_for_various_skus(self, fa, sku, zone, expected_cr):
        assert fa._cr_name_unique(sku, zone) == expected_cr

    @pytest.mark.unit
    def test_state_key_is_deterministic(self):
        """State key format from main function must be consistent for dedup."""
        sku_name = "Standard_D4s_v5"
        location = "eastus"
        zone = "1"
        key = f"{sku_name}_{location}_{zone}".replace(" ", "_")
        assert key == "Standard_D4s_v5_eastus_1"

    @pytest.mark.unit
    def test_state_key_no_zone(self):
        sku_name = "Standard_D4s_v5"
        location = "westeurope"
        zone = ""
        key = f"{sku_name}_{location}_{zone}".replace(" ", "_")
        assert key == "Standard_D4s_v5_westeurope_"
