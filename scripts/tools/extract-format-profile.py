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
GENERATOR_VERSION = 2

# Неуникальные local-name. Правило без ownerLocalName запрещено (то же множество в layout.py и FormatProfile.ps1).
_AMBIGUOUS_PROPERTY_NAMES = frozenset({"Caption", "ShortCaption", "ClientApplicationTheme"})
_CONFIGURATION_SCOPE = ("configurationProperty", "Properties", "Configuration")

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


def _configuration_properties(root: ET.Element) -> ET.Element | None:
    """Прямой ребёнок Configuration/Properties. Иначе первый Properties в файле."""
    for el in root.iter():
        if _local(el.tag) != "Configuration":
            continue
        for child in list(el):
            if _local(child.tag) == "Properties":
                return child
        return None
    return _find_props(root)


def _config_property_names(cfg_xml: Path) -> set[str]:
    tree = ET.parse(cfg_xml)
    props = _configuration_properties(tree.getroot())
    if props is None:
        return set()
    names: set[str] = set()
    for child in list(props):
        names.add(_local(child.tag))
    return names


def _config_defaults(cfg_xml: Path) -> dict[str, str]:
    tree = ET.parse(cfg_xml)
    props = _configuration_properties(tree.getroot())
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


def _scope_tuple(parent: str, ancestors: tuple[str, ...]) -> tuple[str, str, str]:
    """role, parentLocalName, ownerLocalName. Владелец пустой у свойств объекта."""
    if parent == "Properties" and "Configuration" in ancestors:
        return _CONFIGURATION_SCOPE
    return ("objectProperty", parent, "")


def _walk_tracked_scopes(
    el: ET.Element,
    ancestors: tuple[str, ...],
    into: dict[str, set[tuple[str, str, str]]],
) -> None:
    local = _local(el.tag)
    if local in _TRACKED_OBJECT_TAGS and ancestors:
        into.setdefault(local, set()).add(_scope_tuple(ancestors[-1], ancestors))
    child_ancestors = ancestors + (local,)
    for child in list(el):
        _walk_tracked_scopes(child, child_ancestors, into)


def _scan_tracked_scopes(dump_dir: Path) -> dict[str, set[tuple[str, str, str]]]:
    found: dict[str, set[tuple[str, str, str]]] = {}
    if not dump_dir.is_dir():
        return found
    for xml_path in dump_dir.rglob("*.xml"):
        try:
            root = ET.parse(xml_path).getroot()
        except (ET.ParseError, OSError) as exc:
            raise SystemExit(f"failed to parse {xml_path}: {exc}") from exc
        _walk_tracked_scopes(root, (), found)
    return found


def _tuples_from_scope_spec(spec: dict, label: str) -> set[tuple[str, str, str]]:
    if not isinstance(spec, dict):
        raise SystemExit(f"{label}: scope must be an object")
    role = spec.get("role")
    if role not in ("configurationProperty", "objectProperty"):
        raise SystemExit(f"{label}: role must be configurationProperty or objectProperty")
    owner = spec.get("ownerLocalName") or ""
    if not isinstance(owner, str):
        raise SystemExit(f"{label}: ownerLocalName must be a string")
    parents: list[str] = []
    many = spec.get("parentLocalNames")
    if many is not None:
        if not isinstance(many, list) or not all(isinstance(p, str) and p for p in many):
            raise SystemExit(f"{label}: parentLocalNames must be a list of names")
        parents.extend(many)
    one = spec.get("parentLocalName")
    if one is not None:
        if not isinstance(one, str) or not one:
            raise SystemExit(f"{label}: parentLocalName must be a non-empty string")
        parents.append(one)
    if not parents:
        raise SystemExit(f"{label}: parentLocalName is required (no global strip)")
    if role == "configurationProperty" and not owner:
        raise SystemExit(f"{label}: configurationProperty requires ownerLocalName")
    return {(role, parent, owner) for parent in parents}


def _build_property_strip_rules(
    property_min: dict[str, str],
    discovered: dict[str, set[tuple[str, str, str]]],
    allow: dict,
) -> list[dict]:
    explicit: dict[str, set[tuple[str, str, str]]] = {}
    for name, spec in allow.get("propertyScope", {}).items():
        explicit[str(name)] = _tuples_from_scope_spec(spec, f"propertyScope.{name}")
    default_spec = allow.get("manualPropertyScope")
    default_tuples: set[tuple[str, str, str]] = set()
    if default_spec is not None:
        default_tuples = _tuples_from_scope_spec(default_spec, "manualPropertyScope")
    manual = {str(name) for name in allow.get("manualPropertyMinVersion", {})}
    rules: list[dict] = []
    for name in property_min:
        got = set(discovered.get(name, ()))
        if name in explicit:
            got |= explicit[name]
        if not got and name in manual:
            got |= set(default_tuples)
        if not got:
            raise SystemExit(
                f"property {name} has no strip scope; refusing a global local-name strip"
            )
        for role, parent, owner in got:
            if not parent:
                raise SystemExit(f"property {name}: empty parentLocalName")
            if name in _AMBIGUOUS_PROPERTY_NAMES and not owner:
                raise SystemExit(
                    f"{name} is not unique in a dump; strip rule must set ownerLocalName "
                    "(refusing a flat global strip)"
                )
        for role, parent, owner in sorted(got):
            rule = {
                "name": name,
                "minVersion": property_min[name],
                "role": role,
                "parentLocalName": parent,
            }
            if owner:
                rule["ownerLocalName"] = owner
            rules.append(rule)
    rules.sort(
        key=lambda r: (
            _parse_ver(r["minVersion"]),
            r["name"],
            r["role"],
            r["parentLocalName"],
            r.get("ownerLocalName", ""),
        )
    )
    return rules


def _build_mobile_strip_rules(mobile_min: dict[str, str]) -> list[dict]:
    return [
        {
            "name": name,
            "minVersion": mobile_min[name],
            "role": "mobileFunctionality",
            "parentLocalName": "functionality",
        }
        for name in mobile_min
    ]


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
    scopes: dict[str, set[tuple[str, str, str]]] = {}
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
        for name in cfg_names:
            if name in _CONFIG_BASELINE_SKIP:
                continue
            scopes.setdefault(name, set()).add(_CONFIGURATION_SCOPE)
        for sub in ("cf-bare-objects", "cf-object-nodes"):
            found = _scan_tracked_scopes(root / sub)
            tracked |= set(found)
            for name, found_scopes in found.items():
                scopes.setdefault(name, set()).update(found_scopes)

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
    property_strip_rules = _build_property_strip_rules(property_min, scopes, allow)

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
    mobile_strip_rules = _build_mobile_strip_rules(mobile_min)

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
        "propertyStripRules": property_strip_rules,
        "mobileFunctionalityMinVersion": mobile_min,
        "mobileStripRules": mobile_strip_rules,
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
        "properties={0} stripRules={1} mobileGates={2} mobileRules={3} mobileBase={4}".format(
            len(profile["propertyMinVersion"]),
            len(profile["propertyStripRules"]),
            len(profile["mobileFunctionalityMinVersion"]),
            len(profile["mobileStripRules"]),
            len(profile["mobileBaseList"]),
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
