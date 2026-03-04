"""Integration tests using dummy data injection and Event Grid validation.

These tests inject synthetic records into Log Analytics via the Logs Ingestion
API and publish test events to Event Grid to validate the end-to-end pipeline.

Test records are tagged with ErrorMessage="[INTEGRATION_TEST]" so they can be
identified and purged.  A session-scoped finalizer in conftest.py submits a
Log Analytics purge request automatically after tests complete.

Prerequisites:
  1. Deploy the infrastructure: terraform apply
  2. Export outputs: terraform output -json > tests/integration/tf_output.json
  3. Be logged in: az login
  4. pip install -r tests/requirements-test.txt
"""

import json
import time
import uuid
from datetime import datetime, timezone, timedelta

import pytest
from azure.identity import DefaultAzureCredential
from azure.monitor.ingestion import LogsIngestionClient
from azure.eventgrid import EventGridPublisherClient
from azure.core.messaging import CloudEvent
from azure.storage.blob import BlobServiceClient
from azure.data.tables import TableServiceClient, UpdateMode

# Marker embedded in every test record so post-run cleanup can target them.
TEST_MARKER = "[INTEGRATION_TEST]"


# ---------------------------------------------------------------------------
# Dummy data generation
# ---------------------------------------------------------------------------

def generate_dummy_records(count: int = 20) -> list[dict]:
    """Generate realistic-looking SKU availability records for testing.

    Every record carries ``TEST_MARKER`` in the ErrorMessage field so it can
    be identified and purged from Log Analytics after the test run.
    """
    skus = [
        ("Standard_D4s_v5", "eastus", "1"),
        ("Standard_E8s_v5", "westeurope", ""),
        ("Standard_D16s_v5", "swedencentral", "2"),
        ("Standard_NC24ads_A100_v4", "eastus", "3"),
    ]
    records = []
    base_time = datetime.now(timezone.utc) - timedelta(hours=count // len(skus))

    for i in range(count):
        sku_name, location, zone = skus[i % len(skus)]
        is_available = i % 5 != 0  # every 5th record is unavailable
        offset = timedelta(minutes=5 * (i // len(skus)))

        state_change = "no_change"
        if i < len(skus):
            state_change = "initial"
        elif not is_available and (i - len(skus)) % 5 == 0:
            state_change = "became_unavailable"
        elif is_available and (i - len(skus) - 1) % 5 == 0:
            state_change = "became_available"

        error_code = "" if is_available else "SkuNotAvailable"
        # Always include the test marker so cleanup can find these records.
        error_message = TEST_MARKER if is_available else f"{TEST_MARKER} The requested VM size is not available."

        records.append({
            "TimeGenerated": (base_time + offset).isoformat(),
            "SkuName": sku_name,
            "Location": location,
            "Zone": zone,
            "Available": is_available,
            "DesiredCount": 1,
            "ErrorCode": error_code,
            "ErrorMessage": error_message,
            "CheckDurationSec": round(1.5 + (i % 10) * 0.3, 2),
            "StateChange": state_change,
        })

    return records


# ---------------------------------------------------------------------------
# Tests
# ---------------------------------------------------------------------------

@pytest.mark.integration
class TestLogsIngestion:
    """Validate that dummy data can be ingested into Log Analytics."""

    def test_ingest_dummy_records(self, tf_output, credential):
        dce_endpoint = tf_output["dce_endpoint"]
        dcr_id = tf_output["dcr_immutable_id"]
        stream = "Custom-SkuAvailability_CL"

        client = LogsIngestionClient(endpoint=dce_endpoint, credential=credential)
        records = generate_dummy_records(20)
        # Should not raise
        client.upload(rule_id=dcr_id, stream_name=stream, logs=records)


@pytest.mark.integration
class TestEventGrid:
    """Validate that events can be published to the Event Grid topic."""

    def test_publish_availability_event(self, tf_output, credential):
        endpoint = tf_output["eventgrid_topic_endpoint"]
        client = EventGridPublisherClient(endpoint, credential)

        event = CloudEvent(
            source="/subscriptions/test/skucheck",
            type="SKU.Availability.Changed",
            subject="Standard_D4s_v5/eastus/1",
            data={
                "sku_name": "Standard_D4s_v5",
                "location": "eastus",
                "zone": "1",
                "desired_count": 1,
                "available": True,
                "checked_at": datetime.now(timezone.utc).isoformat(),
                "_test": True,
            },
        )
        # Should not raise
        client.send([event])

    def test_publish_unavailable_event(self, tf_output, credential):
        endpoint = tf_output["eventgrid_topic_endpoint"]
        client = EventGridPublisherClient(endpoint, credential)

        event = CloudEvent(
            source="/subscriptions/test/skucheck",
            type="SKU.Availability.Changed",
            subject="Standard_NC24ads_A100_v4/eastus",
            data={
                "sku_name": "Standard_NC24ads_A100_v4",
                "location": "eastus",
                "zone": None,
                "desired_count": 1,
                "available": False,
                "error_code": "SkuNotAvailable",
                "checked_at": datetime.now(timezone.utc).isoformat(),
                "_test": True,
            },
        )
        client.send([event])


@pytest.mark.integration
class TestStateTable:
    """Validate state table read/write operations."""

    def test_write_and_read_state(self, tf_output, credential):
        storage_name = tf_output["storage_account_name"]
        table_url = f"https://{storage_name}.table.core.windows.net"
        svc = TableServiceClient(endpoint=table_url, credential=credential)
        svc.create_table_if_not_exists("skuavailabilitystate")
        table = svc.get_table_client("skuavailabilitystate")

        test_key = f"test_{uuid.uuid4().hex[:8]}"
        table.upsert_entity(
            {
                "PartitionKey": "sku",
                "RowKey": test_key,
                "available": True,
                "detail": "integration-test",
                "updated": datetime.now(timezone.utc).isoformat(),
            },
            mode=UpdateMode.REPLACE,
        )

        entity = table.get_entity(partition_key="sku", row_key=test_key)
        assert entity["available"] is True

        # Cleanup
        table.delete_entity(partition_key="sku", row_key=test_key)


@pytest.mark.integration
class TestBlobConfig:
    """Validate the SKU config blob can be read."""

    def test_read_sku_config(self, tf_output, credential):
        storage_name = tf_output["storage_account_name"]
        blob_url = f"https://{storage_name}.blob.core.windows.net"
        svc = BlobServiceClient(account_url=blob_url, credential=credential)
        blob = svc.get_blob_client(container="sku-config", blob="sku_config.json")

        data = json.loads(blob.download_blob().readall())
        assert "skus" in data
        assert isinstance(data["skus"], list)
        assert len(data["skus"]) > 0

    def test_config_schema_matches(self, tf_output, credential):
        storage_name = tf_output["storage_account_name"]
        blob_url = f"https://{storage_name}.blob.core.windows.net"
        svc = BlobServiceClient(account_url=blob_url, credential=credential)
        blob = svc.get_blob_client(container="sku-config", blob="sku_config.json")

        data = json.loads(blob.download_blob().readall())
        for sku in data["skus"]:
            assert "sku_name" in sku
            assert "location" in sku
