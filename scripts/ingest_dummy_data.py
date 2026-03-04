#!/usr/bin/env python3
"""Ingest dummy SKU availability data into Log Analytics for testing.

This script pushes synthetic records into the SkuAvailability_CL custom table
via the Logs Ingestion API (DCE/DCR), simulating realistic availability
patterns including state transitions.

Usage:
    # Using terraform outputs:
    terraform output -json > tf_output.json
    python scripts/ingest_dummy_data.py --tf-output tf_output.json --records 100

    # Or specify endpoints directly:
    python scripts/ingest_dummy_data.py \\
        --dce-endpoint https://dce-xxx.ingest.monitor.azure.com \\
        --dcr-id dcr-xxx \\
        --records 100

Requires: pip install azure-identity azure-monitor-ingestion
"""

import argparse
import json
import random
import sys
from datetime import datetime, timezone, timedelta

from azure.identity import DefaultAzureCredential
from azure.monitor.ingestion import LogsIngestionClient


# ---------------------------------------------------------------------------
# Synthetic data generation
# ---------------------------------------------------------------------------

SAMPLE_SKUS = [
    ("Standard_D4s_v5", "eastus", "1"),
    ("Standard_D4s_v5", "eastus", "2"),
    ("Standard_E8s_v5", "westeurope", ""),
    ("Standard_D16s_v5", "westeurope", "1"),
    ("Standard_E4s_v5", "swedencentral", "2"),
    ("Standard_D8as_v5", "swedencentral", "3"),
    ("Standard_NC24ads_A100_v4", "eastus", "1"),
    ("Standard_D4s_v5", "northeurope", ""),
]

ERROR_CODES = [
    ("SkuNotAvailable", "The requested VM size is not available in the current region."),
    ("OverconstrainedAllocationRequest", "Allocation failed. Reduce constraints."),
    ("AllocationFailed", "Azure allocation failed for the requested resources."),
]


def generate_records(
    count: int = 100,
    time_span_hours: int = 24,
    unavailability_pct: float = 0.15,
) -> list[dict]:
    """Generate *count* synthetic availability records spread over *time_span_hours*.

    Simulates realistic patterns:
    - Most checks succeed (available=True)
    - Occasional unavailability windows lasting several consecutive checks
    - State transitions (became_available / became_unavailable)
    """
    base = datetime.now(timezone.utc) - timedelta(hours=time_span_hours)
    interval = timedelta(hours=time_span_hours) / max(count // len(SAMPLE_SKUS), 1)

    # Track state per SKU for realistic transitions
    state: dict[tuple, bool | None] = {}
    records = []

    for i in range(count):
        sku_name, location, zone = SAMPLE_SKUS[i % len(SAMPLE_SKUS)]
        key = (sku_name, location, zone)
        ts = base + interval * (i // len(SAMPLE_SKUS))

        # Decide availability – create occasional unavailability windows
        if random.random() < unavailability_pct:
            is_available = False
        else:
            is_available = True

        # GPU SKUs have higher unavailability
        if "NC" in sku_name and random.random() < 0.4:
            is_available = False

        # Determine state change
        prev = state.get(key)
        if prev is None:
            state_change = "initial"
        elif is_available and prev is not True:
            state_change = "became_available"
        elif not is_available and prev is True:
            state_change = "became_unavailable"
        else:
            state_change = "no_change"

        state[key] = is_available

        error_code, error_message = "", ""
        if not is_available:
            error_code, error_message = random.choice(ERROR_CODES)

        records.append({
            "TimeGenerated": ts.isoformat(),
            "SkuName": sku_name,
            "Location": location,
            "Zone": zone,
            "Available": is_available,
            "DesiredCount": 1,
            "ErrorCode": error_code,
            "ErrorMessage": error_message,
            "CheckDurationSec": round(random.uniform(0.5, 8.0), 2),
            "StateChange": state_change,
        })

    return records


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def main():
    parser = argparse.ArgumentParser(description="Ingest dummy SKU availability data into Log Analytics.")
    parser.add_argument("--tf-output", help="Path to terraform output JSON file")
    parser.add_argument("--dce-endpoint", help="Data Collection Endpoint URL")
    parser.add_argument("--dcr-id", help="Data Collection Rule immutable ID")
    parser.add_argument("--stream", default="Custom-SkuAvailability_CL", help="DCR stream name")
    parser.add_argument("--records", type=int, default=100, help="Number of records to generate")
    parser.add_argument("--hours", type=int, default=24, help="Time span in hours for generated data")
    parser.add_argument("--unavailability-pct", type=float, default=0.15, help="Fraction of checks to mark unavailable (0.0-1.0)")
    parser.add_argument("--dry-run", action="store_true", help="Print records without ingesting")
    args = parser.parse_args()

    # Resolve DCE/DCR from terraform output or CLI args
    if args.tf_output:
        with open(args.tf_output) as f:
            raw = json.load(f)
        tf = {k: v["value"] if isinstance(v, dict) and "value" in v else v for k, v in raw.items()}
        dce = tf["dce_endpoint"]
        dcr = tf["dcr_immutable_id"]
    elif args.dce_endpoint and args.dcr_id:
        dce = args.dce_endpoint
        dcr = args.dcr_id
    else:
        parser.error("Provide either --tf-output or both --dce-endpoint and --dcr-id")
        return

    records = generate_records(
        count=args.records,
        time_span_hours=args.hours,
        unavailability_pct=args.unavailability_pct,
    )

    if args.dry_run:
        print(json.dumps(records, indent=2))
        print(f"\n[dry-run] Would ingest {len(records)} records.")
        return

    print(f"Ingesting {len(records)} dummy records into {args.stream}...")
    credential = DefaultAzureCredential()
    client = LogsIngestionClient(endpoint=dce, credential=credential)
    client.upload(rule_id=dcr, stream_name=args.stream, logs=records)
    print(f"Successfully ingested {len(records)} records.")

    # Summary
    avail = sum(1 for r in records if r["Available"])
    unavail = len(records) - avail
    transitions = sum(1 for r in records if r["StateChange"] in ("became_available", "became_unavailable"))
    print(f"  Available: {avail}, Unavailable: {unavail}, State transitions: {transitions}")


if __name__ == "__main__":
    main()
