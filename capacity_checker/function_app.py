import json
import logging
import os
import time
from datetime import datetime, timezone

import azure.functions as func
from azure.identity import ManagedIdentityCredential
from azure.data.tables import TableServiceClient, UpdateMode
from azure.storage.blob import BlobServiceClient
from azure.mgmt.compute import ComputeManagementClient
from azure.mgmt.compute.models import (
    CapacityReservation,
    CapacityReservationGroup,
    Sku,
)
from azure.core.exceptions import HttpResponseError
from azure.eventgrid import EventGridPublisherClient
from azure.core.messaging import CloudEvent
from azure.monitor.ingestion import LogsIngestionClient

app = func.FunctionApp()

# ---------------------------------------------------------------------------
# Configuration – sourced from Function App settings
# ---------------------------------------------------------------------------
STORAGE_ACCOUNT_NAME = os.environ["STORAGE_ACCOUNT_NAME"]
CONFIG_CONTAINER = os.environ["CONFIG_CONTAINER_NAME"]
CONFIG_BLOB = os.environ["CONFIG_BLOB_NAME"]
SUBSCRIPTION_ID = os.environ["AZURE_SUBSCRIPTION_ID"]
CHECKS_RG = os.environ["CHECKS_RESOURCE_GROUP_NAME"]
EVENTGRID_ENDPOINT = os.environ["EVENTGRID_TOPIC_ENDPOINT"]
STATE_TABLE = os.environ.get("STATE_TABLE_NAME", "skuavailabilitystate")
DCE_ENDPOINT = os.environ.get("DCE_ENDPOINT", "")
DCR_RULE_ID = os.environ.get("DCR_RULE_ID", "")
DCR_STREAM = os.environ.get("DCR_STREAM", "Custom-SkuAvailability_CL")
CLIENT_ID = os.environ.get("AZURE_CLIENT_ID")

# Timeout for a single capacity-reservation LRO (seconds)
CR_TIMEOUT_SEC = int(os.environ.get("CR_TIMEOUT_SEC", "240"))


def _get_credential() -> ManagedIdentityCredential:
    return ManagedIdentityCredential(client_id=CLIENT_ID)


# ---------------------------------------------------------------------------
# Helpers – blob config
# ---------------------------------------------------------------------------

def load_sku_config(credential) -> list[dict]:
    """Download the SKU check list from Azure Blob Storage."""
    blob_url = f"https://{STORAGE_ACCOUNT_NAME}.blob.core.windows.net"
    blob_service = BlobServiceClient(account_url=blob_url, credential=credential)
    blob_client = blob_service.get_blob_client(container=CONFIG_CONTAINER, blob=CONFIG_BLOB)
    data = json.loads(blob_client.download_blob().readall())
    return data.get("skus", [])


# ---------------------------------------------------------------------------
# Helpers – on-demand Capacity Reservation probe
# ---------------------------------------------------------------------------

def _crg_name(location: str, zone: str) -> str:
    """Deterministic Capacity Reservation Group name per location+zone-type.

    Zonal checks share a group with zones=["1","2","3"].
    Non-zonal checks get a separate group with no zones so that
    reservations are not forced to specify a zone.
    """
    if zone:
        return f"crg-skucheck-{location}-zonal"
    return f"crg-skucheck-{location}-regional"


def _cr_name(sku_name: str) -> str:
    """Deterministic Capacity Reservation name per SKU."""
    return f"cr-{sku_name.lower().replace('_', '-')}"


# Track which CRGs we've already ensured this invocation to avoid redundant calls.
_crg_ensured: set[str] = set()


def ensure_capacity_reservation_group(
    compute: ComputeManagementClient,
    location: str,
    zone: str,
) -> str:
    """Create (or confirm) a Capacity Reservation Group for *location*.

    Zonal checks → group with zones=["1","2","3"].
    Non-zonal checks → group with no zones (regional).
    """
    group_name = _crg_name(location, zone)
    if group_name in _crg_ensured:
        return group_name

    params = CapacityReservationGroup(
        location=location,
        zones=["1", "2", "3"] if zone else None,
        tags={"managed-by": "sku-availability-check"},
    )
    try:
        compute.capacity_reservation_groups.create_or_update(
            CHECKS_RG, group_name, params,
        )
        logging.info("Ensured capacity reservation group %s in %s.", group_name, location)
    except HttpResponseError as exc:
        logging.error(
            "Failed to create capacity reservation group %s: %s",
            group_name, exc,
        )
        raise
    _crg_ensured.add(group_name)
    return group_name


def _cr_name_unique(sku_name: str, zone: str) -> str:
    """Deterministic Capacity Reservation name per SKU+zone to avoid
    conflicts when the same SKU is checked in multiple zones within
    the same group."""
    base = f"cr-{sku_name.lower().replace('_', '-')}"
    return f"{base}-z{zone}" if zone else base


def check_capacity_reservation(
    compute: ComputeManagementClient,
    location: str,
    sku_name: str,
    zone: str = "",
    desired_count: int = 1,
) -> tuple[bool, str, str]:
    """Attempt to create a Capacity Reservation as an availability probe.

    Returns:
        (available, error_code, error_message)
    """
    group_name = ensure_capacity_reservation_group(compute, location, zone)
    cr_name = _cr_name_unique(sku_name, zone)

    params = CapacityReservation(
        location=location,
        sku=Sku(name=sku_name, capacity=desired_count),
        zones=[zone] if zone else None,
    )

    try:
        poller = compute.capacity_reservations.begin_create_or_update(
            CHECKS_RG, group_name, cr_name, params,
        )
        poller.result(timeout=CR_TIMEOUT_SEC)
        logging.info("Capacity reservation succeeded for %s in %s (zone=%s).", sku_name, location, zone or "any")
        return True, "", ""
    except HttpResponseError as exc:
        code = exc.error.code if exc.error else "Unknown"
        msg = exc.error.message if exc.error else str(exc)
        logging.info(
            "Capacity reservation failed for %s in %s (zone=%s): [%s] %s",
            sku_name, location, zone or "any", code, msg,
        )
        return False, code, msg
    except Exception as exc:
        logging.exception("Unexpected error during capacity reservation for %s.", sku_name)
        return False, "UnexpectedError", str(exc)


def delete_capacity_reservation(
    compute: ComputeManagementClient,
    location: str,
    sku_name: str,
    zone: str = "",
):
    """Best-effort cleanup: delete the probe reservation."""
    group_name = _crg_name(location, zone)
    cr_name = _cr_name_unique(sku_name, zone)
    try:
        poller = compute.capacity_reservations.begin_delete(
            CHECKS_RG, group_name, cr_name,
        )
        poller.result(timeout=CR_TIMEOUT_SEC)
        logging.info("Deleted capacity reservation %s/%s.", group_name, cr_name)
    except Exception:
        logging.warning("Could not delete capacity reservation %s/%s – manual cleanup may be needed.", group_name, cr_name)


# ---------------------------------------------------------------------------
# Helpers – state + eventing + logs
# ---------------------------------------------------------------------------

def _table_client(credential):
    """Return a TableClient – creates the state table if it doesn't exist."""
    table_url = f"https://{STORAGE_ACCOUNT_NAME}.table.core.windows.net"
    svc = TableServiceClient(endpoint=table_url, credential=credential)
    svc.create_table_if_not_exists(STATE_TABLE)
    return svc.get_table_client(STATE_TABLE)


def get_previous_state(table, key: str) -> bool | None:
    """Return the last known availability for the given check key, or None."""
    try:
        entity = table.get_entity(partition_key="sku", row_key=key)
        return entity.get("available")
    except Exception:
        return None


def upsert_state(table, key: str, available: bool, detail: str):
    """Persist the current availability state."""
    table.upsert_entity(
        {
            "PartitionKey": "sku",
            "RowKey": key,
            "available": available,
            "detail": detail,
            "updated": datetime.now(timezone.utc).isoformat(),
        },
        mode=UpdateMode.REPLACE,
    )


def publish_event(credential, events: list[CloudEvent]):
    """Publish one or more CloudEvent notifications to Event Grid."""
    if not events:
        return
    client = EventGridPublisherClient(EVENTGRID_ENDPOINT, credential)
    client.send(events)


def ingest_logs(credential, log_entries: list[dict]):
    """Send SKU availability records to the custom Log Analytics table
    via the Logs Ingestion API (DCE / DCR)."""
    if not log_entries or not DCE_ENDPOINT or not DCR_RULE_ID:
        logging.warning("Logs Ingestion skipped – DCE/DCR not configured or no entries.")
        return
    client = LogsIngestionClient(endpoint=DCE_ENDPOINT, credential=credential)
    client.upload(rule_id=DCR_RULE_ID, stream_name=DCR_STREAM, logs=log_entries)
    logging.info("Ingested %d record(s) into Log Analytics.", len(log_entries))


# ---------------------------------------------------------------------------
# Timer-triggered function
# ---------------------------------------------------------------------------

@app.function_name("sku_availability_check")
@app.timer_trigger(
    schedule="%SCHEDULE%",
    arg_name="timer",
    run_on_startup=False,
)
def sku_availability_check(timer: func.TimerRequest) -> None:
    credential = _get_credential()

    # 1. Load desired SKU checks from blob config
    checks = load_sku_config(credential)
    if not checks:
        logging.warning("No SKU checks configured – nothing to do.")
        return

    logging.info("Loaded %d SKU check(s) from config.", len(checks))

    compute = ComputeManagementClient(credential, SUBSCRIPTION_ID)
    table = _table_client(credential)
    events: list[CloudEvent] = []
    log_entries: list[dict] = []

    # 2. For each requested SKU, attempt an on-demand capacity reservation
    for chk in checks:
        sku_name = chk["sku_name"]
        location = chk["location"]
        zone = chk.get("zone", "")
        desired_count = chk.get("desired_count", 1)
        state_key = f"{sku_name}_{location}_{zone}".replace(" ", "_")

        t0 = time.monotonic()
        is_available, error_code, error_message = check_capacity_reservation(
            compute, location, sku_name, zone, desired_count,
        )
        duration_sec = round(time.monotonic() - t0, 2)

        # Clean up successful reservation immediately to avoid charges
        if is_available:
            delete_capacity_reservation(compute, location, sku_name, zone)

        detail = f"available={is_available} error={error_code}" if error_code else f"available={is_available}"

        # 3. Compare with previous state
        prev = get_previous_state(table, state_key)
        upsert_state(table, state_key, is_available, detail)

        if prev is None:
            state_change = "initial"
        elif is_available and prev is not True:
            state_change = "became_available"
        elif not is_available and prev is True:
            state_change = "became_unavailable"
        else:
            state_change = "no_change"

        # 4. Log every check to Log Analytics
        log_entries.append({
            "TimeGenerated": datetime.now(timezone.utc).isoformat(),
            "SkuName": sku_name,
            "Location": location,
            "Zone": zone or "",
            "Available": is_available,
            "DesiredCount": desired_count,
            "ErrorCode": error_code,
            "ErrorMessage": error_message,
            "CheckDurationSec": duration_sec,
            "StateChange": state_change,
        })

        # 5. Build events for state transitions
        if state_change == "became_available" or (state_change == "initial" and is_available):
            logging.info(
                "SKU %s in %s (zone=%s) is NOW AVAILABLE.",
                sku_name, location, zone or "any",
            )
            events.append(
                CloudEvent(
                    source=f"/subscriptions/{SUBSCRIPTION_ID}/skucheck",
                    type="SKU.Availability.Changed",
                    subject=f"{sku_name}/{location}/{zone}" if zone else f"{sku_name}/{location}",
                    data={
                        "sku_name": sku_name,
                        "location": location,
                        "zone": zone or None,
                        "desired_count": desired_count,
                        "available": True,
                        "checked_at": datetime.now(timezone.utc).isoformat(),
                    },
                )
            )
        elif state_change == "became_unavailable":
            logging.info(
                "SKU %s in %s (zone=%s) is NO LONGER available. [%s] %s",
                sku_name, location, zone or "any", error_code, error_message,
            )
            events.append(
                CloudEvent(
                    source=f"/subscriptions/{SUBSCRIPTION_ID}/skucheck",
                    type="SKU.Availability.Changed",
                    subject=f"{sku_name}/{location}/{zone}" if zone else f"{sku_name}/{location}",
                    data={
                        "sku_name": sku_name,
                        "location": location,
                        "zone": zone or None,
                        "desired_count": desired_count,
                        "available": False,
                        "error_code": error_code,
                        "checked_at": datetime.now(timezone.utc).isoformat(),
                    },
                )
            )
        else:
            logging.debug(
                "SKU %s in %s (zone=%s) – no state change (available=%s).",
                sku_name, location, zone or "any", is_available,
            )

    # 6. Publish events
    if events:
        logging.info("Publishing %d availability event(s) to Event Grid.", len(events))
        publish_event(credential, events)
    else:
        logging.info("No availability changes detected.")

    # 7. Ingest all check results into Log Analytics for dashboards & history
    ingest_logs(credential, log_entries)
