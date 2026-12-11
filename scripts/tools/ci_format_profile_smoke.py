#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CI smoke: extract --check + convert/detect format-profile checks."""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
TOOLS = Path(__file__).resolve().parent
PY_LIB = REPO / "scripts" / "lib" / "python"
GOLDEN = REPO / "testdata" / "golden" / "format"


def _run_extract_check() -> None:
    cmd = [sys.executable, str(TOOLS / "extract-format-profile.py"), "--check"]
    print("+", " ".join(cmd))
    subprocess.check_call(cmd, cwd=str(REPO))


def _ensure_import_path() -> None:
    sys.path.insert(0, str(PY_LIB))


def _smoke_detect_and_convert() -> None:
    from configdump.layout import (  # noqa: WPS433
        convert_xml_to_format_version,
        detect_dump_format_version,
        format_version_from_xml_head,
        load_format_profile,
    )

    profile = load_format_profile()
    assert profile["supportedRange"]["min"] == "2.13"
    assert profile["supportedRange"]["max"] == "2.20"
    assert profile["propertyMinVersion"]["UseOneCommand"] == "2.14"
    assert "SpeechToText" in profile["mobileFunctionalityMinVersion"]

    # Detection must ignore <?xml version="1.0"?>.
    empty_220 = GOLDEN / "2.20" / "cf-empty-infobase"
    detected = detect_dump_format_version(empty_220)
    if detected != "2.20":
        raise AssertionError(f"detect_dump_format_version(2.20 empty) => {detected!r}")

    cfg = (empty_220 / "Configuration.xml").read_text(encoding="utf-8")
    head_ver = format_version_from_xml_head(cfg)
    if head_ver != "2.20":
        raise AssertionError(f"format_version_from_xml_head => {head_ver!r}")

    sub_220 = (
        GOLDEN / "2.20" / "cf-bare-objects" / "Subsystems" / "Подсистема1.xml"
    ).read_text(encoding="utf-8")
    if "UseOneCommand" not in sub_220:
        raise AssertionError("expected UseOneCommand in 2.20 subsystem golden")

    unchanged = convert_xml_to_format_version(sub_220, "2.20")
    if unchanged is not sub_220:
        raise AssertionError("already-correct 2.20 XML must be returned unchanged (same object)")
    if "UseOneCommand" not in unchanged:
        raise AssertionError("early-exit must keep properties allowed in 2.20")

    converted = convert_xml_to_format_version(sub_220, "2.13")
    if "UseOneCommand" in converted:
        raise AssertionError("UseOneCommand must be stripped for target 2.13")
    if not re.search(r'<MetaDataObject\b[^>]*\bversion="2\.13"', converted):
        raise AssertionError("MetaDataObject/@version must become 2.13")
    if re.search(r'<\?xml[^>]*version="2\.13"', converted):
        raise AssertionError("XML declaration must stay 1.0")

    # CompatibilityMode: keep older, cap newer.
    sample = (
        '<?xml version="1.0"?>\n'
        '<MetaDataObject version="2.20">'
        "<CompatibilityMode>Version8_3_14</CompatibilityMode>"
        "<ConfigurationExtensionCompatibilityMode>Version8_3_25</ConfigurationExtensionCompatibilityMode>"
        "</MetaDataObject>"
    )
    out = convert_xml_to_format_version(sample, "2.17")
    if "<CompatibilityMode>Version8_3_14</CompatibilityMode>" not in out:
        raise AssertionError("older CompatibilityMode must be kept")
    if "<ConfigurationExtensionCompatibilityMode>Version8_3_24</ConfigurationExtensionCompatibilityMode>" not in out:
        raise AssertionError("newer extension CompatibilityMode must cap to 2.17 target")

    print("smoke convert/detect: OK")


def main() -> int:
    _run_extract_check()
    _ensure_import_path()
    _smoke_detect_and_convert()
    print("ci_format_profile_smoke: PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
