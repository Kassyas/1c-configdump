#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Extract format-profile.json from testdata/golden dumps (+ allowlist overlays)."""
from __future__ import annotations

import argparse
import json
import re
import sys
from datetime import date
from pathlib import Path
from xml.etree import ElementTree as ET

REPO_ROOT = Path(__file__).resolve().parents[2]
GOLDEN_ROOT = REPO_ROOT / "testdata" / "golden" / "format"
ALLOWLIST_PATH = REPO_ROOT / "scripts" / "lib" / "format-profile-allowlist.json"
OUT_PATH = REPO_ROOT / "scripts" / "lib" / "format-profile.json"

VERSIONS = ("2.13", "2.14", "2.15", "2.16", "2.17", "2.18", "2.19", "2.20")
GENERATOR_VERSION = 1

# Always-present Configuration property local names (not version gates).
_CONFIG_BASELINE_SKIP = {
    "Name",
    "Synonym",
    "Comment",
    "NamePrefix",
    "ConfigurationExtensionCompatibilityMode",
    "DefaultRunMode",
    "UsePurposes",
    "ScriptVariant",
    "DefaultRoles",
    "Vendor",
    "Version",
    "UpdateCatalogAddress",
    "IncludeHelpInContents",
    "UseManagedFormInOrdinaryApplication",
    "UseOrdinaryFormInManagedApplication",
    "AdditionalFullTextSearchDictionaries",
    "CommonSettingsStorage",
    "ReportsUserSettingsStorage",
    "ReportsVariantsStorage",
    "FormDataSettingsStorage",
    "DynamicListsUserSettingsStorage",
    "URLExternalDataStorage",
    "Content",
    "DefaultReportForm",
    "DefaultReportVariantForm",
    "DefaultReportSettingsForm",
    "DefaultDynamicListSettingsForm",
    "DefaultSearchForm",
    "DefaultDataHistoryChangeHistoryForm",
    "DefaultDataHistoryVersionDataForm",
    "DefaultDataHistoryVersionDifferencesForm",
    "DefaultCollaborationSystemUsersChoiceForm",
    "RequiredMobileApplicationPermissions",
    "UsedMobileApplicationFunctionalities",
    "StandaloneConfigurationRestrictionRoles",
    "MobileApplicationURLs",
    "MainClientApplicationWindowMode",
    "DefaultInterface",
    "DefaultStyle",
    "DefaultLanguage",
    "BriefInformation",
    "DetailedInformation",
    "Copyright",
    "VendorInformationAddress",
    "ConfigurationInformationAddress",
    "DataLockControlMode",
    "ObjectAutonumerationMode",
    "ModalityUseMode",
    "SynchronousPlatformExtensionAndAddInCallUseMode",
    "InterfaceCompatibilityMode",
    "CompatibilityMode",
    "DefaultConstantsForm",
    "ObjectBelonging",
    "ConfigurationExtensionPurpose",
    "KeepMappingToExtendedConfigurationObjectsByIDs",
}

# Object-level tags we track across bare/object-nodes trees (beyond Configuration).
_TRACKED_OBJECT_TAGS = {
    "UseOneCommand",
    "TypeReductionMode",
    "LineNumberLength",
    "AdditionalIndexes",
    "BinaryDataStorageMode",
    "BinaryDataBlockStorageUseMode",
    "BinaryDataStorageLocationUse",
    "DefaultReportAppearanceTemplate",
    "DatabaseTablespacesUseMode",
    "AllowedIncomingShareRequestTypes",
}

_LOCAL = re.compile(r"}?([A-Za-z_][A-Za-z0-9_]*)$")
_MOBILE_NAME = re.compile(
    r"<(?:[A-Za-z0-9_]+:)?functionality>\s*"
    r"<(?:[A-Za-z0-9_]+:)?functionality>\s*([A-Za-z0-9_]+)\s*</",
    re.S,
)


def _local(tag: str) -> str:
    m = _LOCAL.search(tag)
    return m.group(1) if m else tag


def _parse_ver(v: str) -> tuple[int, ...]:
    parts = [int(x) for x in v.split(".")]
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts)


def _min_ver(a: str, b: str) -> str:
    return a if _parse_ver(a) <= _parse_ver(b) else b


def _text(el: ET.Element | None) -> str:
    if el is None or el.text is None:
        return ""
    return el.text.strip()


def _find_props(root: ET.Element) -> ET.Element | None:
    for el in root.iter():
        if _local(el.tag) == "Properties":
            return el
    return None


def _config_property_names(cfg_xml: Path) -> set[str]:
    tree = ET.parse(cfg_xml)
    props = _find_props(tree.getroot())
    if props is None:
        return set()
    names: set[str] = set()
    for child in list(props):
        names.add(_local(child.tag))
    return names


def _config_defaults(cfg_xml: Path) -> dict[str, str]:
    tree = ET.parse(cfg_xml)
    props = _find_props(tree.getroot())
    out: dict[str, str] = {}
    if props is None:
        return out
    wanted = (
        "CompatibilityMode",
        "ConfigurationExtensionCompatibilityMode",
        "InterfaceCompatibilityMode",
        "ModalityUseMode",
        "SynchronousPlatformExtensionAndAddInCallUseMode",
        "DatabaseTablespacesUseMode",
    )
    for child in list(props):
        name = _local(child.tag)
        if name in wanted:
            out[name] = _text(child)
    return out


def _mobile_list(cfg_xml: Path) -> list[tuple[str, str]]:
    text = cfg_xml.read_text(encoding="utf-8")
    # pairs: name + nearest use
    block = re.search(
        r"<UsedMobileApplicationFunctionalities>(.*?)</UsedMobileApplicationFunctionalities>",
        text,
        re.S,
    )
    if not block:
        return []
    inner = block.group(1)
    items: list[tuple[str, str]] = []
    for m in re.finditer(
        r"<(?:[A-Za-z0-9_]+:)?functionality>\s*"
        r"<(?:[A-Za-z0-9_]+:)?functionality>\s*([A-Za-z0-9_]+)\s*</(?:[A-Za-z0-9_]+:)?functionality>\s*"
        r"<(?:[A-Za-z0-9_]+:)?use>\s*([^<]*?)\s*</(?:[A-Za-z0-9_]+:)?use>",
        inner,
        re.S,
    ):
        items.append((m.group(1), m.group(2).strip().lower()))
    return items


def _scan_tracked_tags(dump_dir: Path) -> set[str]:
    found: set[str] = set()
    if not dump_dir.is_dir():
        return found
    # Fast path: regex over file text for tracked names only.
    patterns = {
        name: re.compile(rf"<(?:[A-Za-z0-9_]+:)?{re.escape(name)}(?:\s|>|/)")
        for name in _TRACKED_OBJECT_TAGS
    }
    for xml_path in dump_dir.rglob("*.xml"):
        try:
            text = xml_path.read_text(encoding="utf-8")
        except OSError:
            continue
        for name, rx in patterns.items():
            if name not in found and rx.search(text):
                found.add(name)
        if found == _TRACKED_OBJECT_TAGS:
            break
    return found


def _platform_minor_by_format() -> dict[str, int]:
    return {
        "2.13": 20,
        "2.14": 21,
        "2.15": 22,
        "2.16": 23,
        "2.17": 24,
        "2.18": 25,
        "2.19": 26,
        "2.20": 27,
    }


def extract() -> dict:
    allow = json.loads(ALLOWLIST_PATH.read_text(encoding="utf-8"))
    property_first: dict[str, str] = {}
    mobile_first: dict[str, str] = {}
    mobile_base: list[str] = []
    mobile_use_true: set[str] = set()
    defaults_by_format: dict[str, dict[str, str]] = {}
    sources: dict[str, list[str]] = {}

    for ver in VERSIONS:
        root = GOLDEN_ROOT / ver
        empty = root / "cf-empty-infobase" / "Configuration.xml"
        if not empty.is_file():
            raise FileNotFoundError(f"missing golden Configuration.xml: {empty}")
        sources[ver] = [
            f"testdata/golden/format/{ver}/cf-empty-infobase",
            f"testdata/golden/format/{ver}/cf-bare-objects",
            f"testdata/golden/format/{ver}/cf-object-nodes",
        ]

        cfg_names = _config_property_names(empty)
        tracked = set(cfg_names)
        for sub in ("cf-bare-objects", "cf-object-nodes"):
            tracked |= _scan_tracked_tags(root / sub)

        for name in tracked:
            if name in _CONFIG_BASELINE_SKIP and name not in _TRACKED_OBJECT_TAGS:
                continue
            # Only gate tags that are tracked or not baseline.
            if name in _CONFIG_BASELINE_SKIP:
                continue
            if name not in property_first:
                property_first[name] = ver
            else:
                property_first[name] = _min_ver(property_first[name], ver)

        mobiles = _mobile_list(empty)
        if ver == "2.13":
            mobile_base = [n for n, _ in mobiles]
        for name, use in mobiles:
            if name not in mobile_first:
                mobile_first[name] = ver
            else:
                mobile_first[name] = _min_ver(mobile_first[name], ver)
            if use == "true":
                mobile_use_true.add(name)

        defaults_by_format[ver] = _config_defaults(empty)

    # Property map: only those that appear after 2.13 (or tracked object tags with first>2.13).
    property_min = {
        k: v
        for k, v in sorted(property_first.items(), key=lambda kv: (_parse_ver(kv[1]), kv[0]))
        if v != "2.13" or k in _TRACKED_OBJECT_TAGS and v != "2.13"
    }
    # Keep tracked tags even when first seen at 2.13? No — if present at 2.13 they are not gates.
    property_min = {
        k: v for k, v in property_first.items() if _parse_ver(v) > _parse_ver("2.13")
    }
    property_min = dict(sorted(property_min.items(), key=lambda kv: (_parse_ver(kv[1]), kv[0])))

    # Merge manual (2.21+) from allowlist — always overlay.
    for k, v in allow.get("manualPropertyMinVersion", {}).items():
        property_min[k] = v
    property_min = dict(sorted(property_min.items(), key=lambda kv: (_parse_ver(kv[1]), kv[0])))

    mobile_min = {
        k: v
        for k, v in mobile_first.items()
        if k not in mobile_base and _parse_ver(v) > _parse_ver("2.13")
    }
    # Anything in mobile_first not in base list of 2.13
    base_set = set(mobile_base)
    mobile_min = {
        k: v for k, v in mobile_first.items() if k not in base_set
    }
    mobile_min = dict(sorted(mobile_min.items(), key=lambda kv: (_parse_ver(kv[1]), kv[0])))

    origin = REPO_ROOT / "testdata" / "golden" / "ORIGIN.md"
    origin_commit = ""
    if origin.is_file():
        for line in origin.read_text(encoding="utf-8").splitlines():
            if line.startswith("Commit:"):
                origin_commit = line.split(":", 1)[1].strip()
                break

    return {
        "generatorVersion": GENERATOR_VERSION,
        "generatedAt": date.today().isoformat(),
        "supportedRange": {"min": "2.13", "max": "2.20"},
        "platformMinorByFormat": _platform_minor_by_format(),
        "propertyMinVersion": property_min,
        "mobileFunctionalityMinVersion": mobile_min,
        "mobileBaseList": mobile_base,
        "mobileUseTrue": sorted(mobile_use_true),
        "defaultsByFormat": defaults_by_format,
        "sources": {
            "goldenCommit": origin_commit,
            "goldenRoot": "testdata/golden/format",
            "allowlist": "scripts/lib/format-profile-allowlist.json",
            "perVersion": sources,
        },
        "allowlistExceptions": allow.get("exceptions", []),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "-o",
        "--output",
        type=Path,
        default=OUT_PATH,
        help="Output JSON path",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Exit 1 if output would differ from existing file",
    )
    args = parser.parse_args()
    profile = extract()
    text = json.dumps(profile, ensure_ascii=False, indent=2) + "\n"
    if args.check:
        if not args.output.is_file():
            print(f"missing {args.output}", file=sys.stderr)
            return 1
        current = args.output.read_text(encoding="utf-8")
        # ignore generatedAt drift
        cur_obj = json.loads(current)
        new_obj = json.loads(text)
        cur_obj.pop("generatedAt", None)
        new_obj.pop("generatedAt", None)
        if cur_obj != new_obj:
            print("format-profile.json is stale; re-run extract-format-profile.py", file=sys.stderr)
            return 1
        print("format-profile.json up to date")
        return 0
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(text, encoding="utf-8")
    print(f"wrote {args.output}")
    print(
        "properties={0} mobileGates={1} mobileBase={2}".format(
            len(profile["propertyMinVersion"]),
            len(profile["mobileFunctionalityMinVersion"]),
            len(profile["mobileBaseList"]),
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
