#!/usr/bin/env python3
"""Test Event Grid end-to-end by publishing a test event and optionally
verifying delivery to a subscription endpoint.

Usage:
    # Using terraform output:
    terraform output -json > tf_output.json
    python scripts/test_eventgrid.py --tf-output tf_output.json

    # Direct:
    python scripts/test_eventgrid.py --endpoint https://egt-xxx.eventgrid.azure.net/api/events

Requires: pip install azure-identity azure-eventgrid
"""

import argparse
import json
from datetime import datetime, timezone

from azure.identity import DefaultAzureCredential
from azure.eventgrid import EventGridPublisherClient
from azure.core.messaging import CloudEvent


def publish_test_events(endpoint: str):
    """Publish a pair of test CloudEvents (available + unavailable)."""
    credential = DefaultAzureCredential()
    client = EventGridPublisherClient(endpoint, credential)

    events = [
        CloudEvent(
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
        ),
        CloudEvent(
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
        ),
    ]

    print(f"Publishing {len(events)} test event(s) to {endpoint}...")
    client.send(events)
    print("Events published successfully.")
    print("\nEvent details:")
    for ev in events:
        status = "AVAILABLE" if ev.data["available"] else "UNAVAILABLE"
        print(f"  [{status}] {ev.subject}")

    print("\nTo verify delivery, check your Event Grid subscription endpoint")
    print("or view metrics in the Azure portal under the Event Grid topic.")


def main():
    parser = argparse.ArgumentParser(description="Test Event Grid by publishing sample events.")
    parser.add_argument("--tf-output", help="Path to terraform output JSON file")
    parser.add_argument("--endpoint", help="Event Grid topic endpoint URL")
    args = parser.parse_args()

    if args.tf_output:
        with open(args.tf_output) as f:
            raw = json.load(f)
        tf = {k: v["value"] if isinstance(v, dict) and "value" in v else v for k, v in raw.items()}
        endpoint = tf["eventgrid_topic_endpoint"]
    elif args.endpoint:
        endpoint = args.endpoint
    else:
        parser.error("Provide either --tf-output or --endpoint")
        return

    publish_test_events(endpoint)


if __name__ == "__main__":
    main()
