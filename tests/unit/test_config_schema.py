"""Unit tests for SKU config validation and loading logic."""

import json
import os
import sys
import pytest

# ---------------------------------------------------------------------------
# Validate sku_config.json structure
# ---------------------------------------------------------------------------

REQUIRED_SKU_FIELDS = {"sku_name", "location"}
OPTIONAL_SKU_FIELDS = {"zone", "desired_count"}
VALID_FIELDS = REQUIRED_SKU_FIELDS | OPTIONAL_SKU_FIELDS

EXAMPLE_CONFIG = os.path.join(
    os.path.dirname(__file__), "..", "..", "examples", "sku_config.json"
)
ROOT_CONFIG = os.path.join(
    os.path.dirname(__file__), "..", "..", "sku_config.json"
)


def _load_config(path: str) -> dict:
    with open(path) as f:
        return json.load(f)


class TestSkuConfigSchema:
    """Validate that every sku_config.json follows the expected schema."""

    @pytest.fixture(params=[EXAMPLE_CONFIG, ROOT_CONFIG], ids=["example", "root"])
    def config(self, request):
        path = request.param
        if not os.path.exists(path):
            pytest.skip(f"{path} not found")
        return _load_config(path)

    @pytest.mark.unit
    def test_top_level_has_skus_key(self, config):
        assert "skus" in config, "Config must have a top-level 'skus' key"

    @pytest.mark.unit
    def test_skus_is_non_empty_list(self, config):
        skus = config["skus"]
        assert isinstance(skus, list), "'skus' must be a list"
        assert len(skus) > 0, "'skus' list must not be empty"

    @pytest.mark.unit
    def test_each_sku_has_required_fields(self, config):
        for i, sku in enumerate(config["skus"]):
            for field in REQUIRED_SKU_FIELDS:
                assert field in sku, f"skus[{i}] is missing required field '{field}'"

    @pytest.mark.unit
    def test_no_unknown_fields(self, config):
        for i, sku in enumerate(config["skus"]):
            unknown = set(sku.keys()) - VALID_FIELDS
            assert not unknown, f"skus[{i}] has unknown fields: {unknown}"

    @pytest.mark.unit
    def test_sku_name_format(self, config):
        for i, sku in enumerate(config["skus"]):
            name = sku["sku_name"]
            assert isinstance(name, str) and name.startswith("Standard_"), (
                f"skus[{i}].sku_name '{name}' should start with 'Standard_'"
            )

    @pytest.mark.unit
    def test_location_is_lowercase_alpha(self, config):
        import re
        for i, sku in enumerate(config["skus"]):
            loc = sku["location"]
            assert re.match(r"^[a-z0-9]+$", loc), (
                f"skus[{i}].location '{loc}' should be a lowercase Azure region name"
            )

    @pytest.mark.unit
    def test_zone_is_valid(self, config):
        for i, sku in enumerate(config["skus"]):
            zone = sku.get("zone", "")
            assert zone in ("", "1", "2", "3"), (
                f"skus[{i}].zone '{zone}' must be '', '1', '2', or '3'"
            )

    @pytest.mark.unit
    def test_desired_count_is_positive_int(self, config):
        for i, sku in enumerate(config["skus"]):
            count = sku.get("desired_count", 1)
            assert isinstance(count, int) and count > 0, (
                f"skus[{i}].desired_count '{count}' must be a positive integer"
            )

    @pytest.mark.unit
    def test_no_duplicate_checks(self, config):
        """Each (sku_name, location, zone) combination must be unique."""
        seen = set()
        for i, sku in enumerate(config["skus"]):
            key = (sku["sku_name"], sku["location"], sku.get("zone", ""))
            assert key not in seen, (
                f"skus[{i}] is a duplicate check: {key}"
            )
            seen.add(key)
