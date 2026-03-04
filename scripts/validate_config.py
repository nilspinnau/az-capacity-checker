#!/usr/bin/env python3
"""Validate the SKU config JSON file before deploying.

Usage:
    python scripts/validate_config.py sku_config.json
    python scripts/validate_config.py examples/sku_config.json
"""

import argparse
import json
import re
import sys

REQUIRED_FIELDS = {"sku_name", "location"}
OPTIONAL_FIELDS = {"zone", "desired_count"}
ALL_FIELDS = REQUIRED_FIELDS | OPTIONAL_FIELDS
VALID_ZONES = {"", "1", "2", "3"}


def validate(path: str) -> list[str]:
    """Validate a sku_config.json file and return a list of error messages."""
    errors = []

    try:
        with open(path) as f:
            data = json.load(f)
    except FileNotFoundError:
        return [f"File not found: {path}"]
    except json.JSONDecodeError as e:
        return [f"Invalid JSON: {e}"]

    if not isinstance(data, dict):
        return ["Root must be a JSON object"]

    if "skus" not in data:
        return ["Missing top-level 'skus' key"]

    skus = data["skus"]
    if not isinstance(skus, list):
        return ["'skus' must be an array"]

    if len(skus) == 0:
        errors.append("Warning: 'skus' array is empty – no checks will run")

    seen = set()
    for i, sku in enumerate(skus):
        prefix = f"skus[{i}]"

        if not isinstance(sku, dict):
            errors.append(f"{prefix}: must be an object")
            continue

        # Required fields
        for field in REQUIRED_FIELDS:
            if field not in sku:
                errors.append(f"{prefix}: missing required field '{field}'")

        # Unknown fields
        unknown = set(sku.keys()) - ALL_FIELDS
        if unknown:
            errors.append(f"{prefix}: unknown fields {unknown}")

        # sku_name validation
        name = sku.get("sku_name", "")
        if name and not name.startswith("Standard_"):
            errors.append(f"{prefix}: sku_name '{name}' should start with 'Standard_'")

        # Location validation
        loc = sku.get("location", "")
        if loc and not re.match(r"^[a-z0-9]+$", loc):
            errors.append(f"{prefix}: location '{loc}' should be lowercase alphanumeric (e.g. 'westeurope')")

        # Zone validation
        zone = sku.get("zone", "")
        if zone not in VALID_ZONES:
            errors.append(f"{prefix}: zone '{zone}' must be one of {VALID_ZONES}")

        # Desired count
        count = sku.get("desired_count", 1)
        if not isinstance(count, int) or count < 1:
            errors.append(f"{prefix}: desired_count must be a positive integer, got {count}")

        # Duplicate check
        key = (sku.get("sku_name"), sku.get("location"), sku.get("zone", ""))
        if key in seen:
            errors.append(f"{prefix}: duplicate check {key}")
        seen.add(key)

    return errors


def main():
    parser = argparse.ArgumentParser(description="Validate SKU config JSON file")
    parser.add_argument("file", help="Path to sku_config.json")
    parser.add_argument("--strict", action="store_true", help="Treat warnings as errors")
    args = parser.parse_args()

    errors = validate(args.file)
    warnings = [e for e in errors if e.startswith("Warning:")]
    real_errors = [e for e in errors if not e.startswith("Warning:")]

    for w in warnings:
        print(f"  ⚠  {w}")
    for e in real_errors:
        print(f"  ✗  {e}")

    if real_errors or (args.strict and warnings):
        print(f"\n✗ Validation failed ({len(real_errors)} error(s), {len(warnings)} warning(s))")
        sys.exit(1)
    else:
        # Count checks
        with open(args.file) as f:
            data = json.load(f)
        n = len(data.get("skus", []))
        print(f"  ✓  {args.file} is valid ({n} SKU check(s) configured)")
        sys.exit(0)


if __name__ == "__main__":
    main()
