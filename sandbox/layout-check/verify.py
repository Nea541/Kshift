#!/usr/bin/env python3
"""Static contract and baseline verifier for the content-layer layout fixture."""

from __future__ import annotations

import hashlib
import json
import struct
import sys
from html.parser import HTMLParser
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
DEMO_HTML = ROOT / "docs" / "design" / "kshift-interaction-demo.html"
FIXTURE_HTML = HERE / "index.html"
FIXTURE_DATA = HERE / "fixture-data.json"
FIXTURE_JS = HERE / "layout-check.js"
FIXTURE_CSS = HERE / "layout-check.css"
BASELINE_MANIFEST = HERE / "baselines" / "manifest.json"


class SlotParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.slot_names: list[str] = []
        self.ids: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        values = dict(attrs)
        if values.get("data-slot"):
            self.slot_names.append(values["data-slot"] or "")
        if values.get("id"):
            self.ids.append(values["id"] or "")


def parse_html(path: Path) -> SlotParser:
    parser = SlotParser()
    parser.feed(path.read_text(encoding="utf-8"))
    return parser


def png_dimensions(data: bytes) -> tuple[int, int]:
    if len(data) < 24 or data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError("not a PNG with IHDR")
    return struct.unpack(">II", data[16:24])


def fail(message: str) -> None:
    print(f"FAIL: {message}", file=sys.stderr)
    raise SystemExit(1)


def main() -> None:
    data = json.loads(FIXTURE_DATA.read_text(encoding="utf-8"))
    if data.get("fixtureVersion") != "layout-check/v1":
        fail("fixtureVersion must be layout-check/v1")

    expected_slots = data.get("contract", {}).get("slotNames", [])
    if not expected_slots:
        fail("contract.slotNames is empty")

    demo_parser = parse_html(DEMO_HTML)
    fixture_parser = parse_html(FIXTURE_HTML)
    demo_slots = set(demo_parser.slot_names)
    fixture_slots = set(fixture_parser.slot_names)

    missing_in_demo = sorted(set(expected_slots) - demo_slots)
    if missing_in_demo:
        fail(f"fixture contract references slots missing from Demo: {missing_in_demo}")
    missing_in_fixture = sorted(set(expected_slots) - fixture_slots)
    unexpected_in_fixture = sorted(fixture_slots - set(expected_slots))
    if missing_in_fixture or unexpected_in_fixture:
        fail(f"fixture slot coverage mismatch: missing={missing_in_fixture}, unexpected={unexpected_in_fixture}")

    duplicate_ids = sorted({item for item in fixture_parser.ids if fixture_parser.ids.count(item) > 1})
    if duplicate_ids:
        fail(f"duplicate ids in fixture: {duplicate_ids}")

    for control_id in ("check-viewport", "check-theme", "check-sidebar", "check-drawer", "check-dataset"):
        if control_id not in fixture_parser.ids:
            fail(f"missing fixture control #{control_id}")

    fixture_text = "\n".join(
        path.read_text(encoding="utf-8")
        for path in (FIXTURE_HTML, FIXTURE_DATA, FIXTURE_JS, FIXTURE_CSS)
    )
    for forbidden in ("http://", "https://", "Sources/", "Apps/", "crates/", "KshiftCore", "KshiftUI"):
        if forbidden in fixture_text:
            fail(f"fixture must stay independent and offline; found {forbidden!r}")

    css = FIXTURE_CSS.read_text(encoding="utf-8")
    for required in (
        'html[data-theme="dark"]',
        "--fixture-bg:",
        ".fixture-truncate",
        ".fixture-clamp",
        '@media (max-width: 760px)',
        'data-sidebar="collapsed"',
    ):
        if required not in css:
            fail(f"missing required fixture CSS contract: {required}")

    js = FIXTURE_JS.read_text(encoding="utf-8")
    if "__kshiftLayoutCheck" not in js:
        fail("fixture JS must expose window.__kshiftLayoutCheck")

    manifest = json.loads(BASELINE_MANIFEST.read_text(encoding="utf-8"))
    if manifest.get("fixtureVersion") != data["fixtureVersion"]:
        fail("baseline manifest fixtureVersion mismatch")
    entries = manifest.get("baselines", [])
    if len(entries) < 4:
        fail("baseline manifest must include at least four shell baselines")

    required_ids = {"desktop-light", "desktop-dark", "compact-collapsed", "mobile-long-content"}
    if not required_ids.issubset({entry.get("id") for entry in entries}):
        fail(f"baseline manifest missing required ids: {sorted(required_ids - {entry.get('id') for entry in entries})}")
    if {entry.get("viewport") for entry in entries} < {"desktop", "compact", "mobile"}:
        fail("baselines must cover desktop, compact and mobile viewports")
    if {entry.get("theme") for entry in entries} < {"light", "dark"}:
        fail("baselines must cover light and dark themes")
    if {entry.get("sidebar") for entry in entries} < {"expanded", "collapsed"}:
        fail("baselines must cover expanded and collapsed sidebar states")
    if "long" not in {entry.get("dataset") for entry in entries}:
        fail("baselines must cover long-content dataset")

    for entry in entries:
        image_path = HERE / entry["file"]
        if not image_path.exists():
            fail(f"missing baseline image: {entry['file']}")
        image_bytes = image_path.read_bytes()
        try:
            width, height = png_dimensions(image_bytes)
        except ValueError as error:
            fail(f"{entry['file']}: {error}")
        if (width, height) != (entry.get("width"), entry.get("height")):
            fail(f"{entry['file']} dimensions mismatch: actual={(width, height)} manifest={(entry.get('width'), entry.get('height'))}")
        digest = hashlib.sha256(image_bytes).hexdigest()
        if digest != entry.get("sha256"):
            fail(f"{entry['file']} sha256 mismatch")

    print(
        "PASS layout-check fixture: "
        f"{len(expected_slots)} contract slots, "
        f"{len(entries)} shell baselines, "
        "light/dark + desktop/compact/mobile coverage, offline and independent"
    )


if __name__ == "__main__":
    main()
