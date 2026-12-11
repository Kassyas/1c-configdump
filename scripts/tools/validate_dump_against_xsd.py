#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Validate format profile / golden dumps against designer XSD.

Modes:
  schema        — compile MDClasses schema for each version (hard fail)
  admissibility — property/mobile names from format-profile.json exist in XSD (allowlist soft)
  document      — validate ALL MetaDataObject XML under allowlisted golden subsets;
                  platform↔XSD gaps only via exceptions[].messageSubstrings
"""
from __future__ import annotations

import argparse
import json
import sys
import tempfile
from pathlib import Path

from lxml import etree

REPO = Path(__file__).resolve().parents[2]
XSD_ROOT = REPO / "third_party" / "xsd"
GOLDEN_ROOT = REPO / "testdata" / "golden" / "format"
PROFILE_PATH = REPO / "scripts" / "lib" / "format-profile.json"
ALLOWLIST_PATH = REPO / "scripts" / "lib" / "format-profile-allowlist.json"
XS = "{http://www.w3.org/2001/XMLSchema}"
MD_NS = "{http://v8.1c.ru/8.3/MDClasses}"
MD_XSD_NAME = "v8.1c.ru-8.3-MDClasses.xsd"
DEFAULT_DOCUMENT_SUBSETS = (
    "cf-empty-infobase",
    "cf-bare-objects",
    "cf-object-nodes",
)

# Secure parser for PR-controlled fixtures (no XXE / external entity SSRF).
SAFE_PARSER = etree.XMLParser(
    resolve_entities=False,
    no_network=True,
    load_dtd=False,
    huge_tree=False,
)


def _load_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def supported_versions(profile: dict) -> tuple[str, ...]:
    """Версии из format-profile.json (реестр), не из литерала в валидаторе."""
    raw = profile.get("supportedVersions")
    if not isinstance(raw, list) or not raw:
        raise SystemExit(
            "format-profile.json has no supportedVersions "
            "(run scripts/tools/extract-format-profile.py)"
        )
    versions: list[str] = []
    for item in raw:
        if not isinstance(item, str) or not item:
            raise SystemExit(
                f"format-profile.json supportedVersions has invalid entry {item!r}"
            )
        versions.append(item)
    versions.sort(key=lambda v: tuple(int(x) for x in v.split(".")))
    return tuple(versions)


def _parse(path: Path) -> etree._ElementTree:
    return etree.parse(str(path), SAFE_PARSER)


def document_ignore_substrings(allow: dict) -> list[str]:
    """Build document ignore list ONLY from exceptions that declare messageSubstrings."""
    patterns: list[str] = []
    seen: set[str] = set()
    for exc in allow.get("exceptions", []):
        for s in exc.get("messageSubstrings") or []:
            if s and s not in seen:
                seen.add(s)
                patterns.append(s)
    # Legacy top-level list (if still present) is merged but must not be the only source.
    for s in allow.get("xsdDocumentIgnoreSubstrings") or []:
        if s and s not in seen:
            seen.add(s)
            patterns.append(s)
    return patterns


def _build_ns_map(xsd_dir: Path) -> dict[str, str]:
    ns_map: dict[str, str] = {}
    for p in xsd_dir.glob("*.xsd"):
        if p.name.startswith("_"):
            continue
        root = _parse(p).getroot()
        ns = root.get("targetNamespace")
        if ns:
            ns_map[ns] = p.name
    return ns_map


def _patched_schema_dir(xsd_dir: Path, tmp: Path) -> Path:
    ns_map = _build_ns_map(xsd_dir)
    for p in xsd_dir.glob("*.xsd"):
        if p.name.startswith("_"):
            continue
        doc = _parse(p)
        root = doc.getroot()
        for imp in root.findall(f"{XS}import"):
            ns = imp.get("namespace")
            if ns and ns in ns_map:
                imp.set("schemaLocation", ns_map[ns])
        out = tmp / p.name
        doc.write(str(out), encoding="utf-8", xml_declaration=True)
    return tmp


def compile_md_schema(xsd_dir: Path) -> etree.XMLSchema:
    with tempfile.TemporaryDirectory(prefix="xsd-") as td:
        patched = _patched_schema_dir(xsd_dir, Path(td))
        md = patched / MD_XSD_NAME
        if not md.is_file():
            raise FileNotFoundError(f"missing {MD_XSD_NAME} in {xsd_dir}")
        return etree.XMLSchema(_parse(md))


def _element_decl_names(xsd_dir: Path) -> set[str]:
    names: set[str] = set()
    for p in xsd_dir.glob("*.xsd"):
        if p.name.startswith("_"):
            continue
        root = _parse(p).getroot()
        for el in root.iter(f"{XS}element"):
            name = el.get("name")
            if name:
                names.add(name)
    return names


def _enum_values(xsd_dir: Path, type_local_name: str) -> set[str] | None:
    for p in xsd_dir.glob("*.xsd"):
        if p.name.startswith("_"):
            continue
        root = _parse(p).getroot()
        for st in root.iter(f"{XS}simpleType"):
            if st.get("name") != type_local_name:
                continue
            return {
                e.get("value")
                for e in st.iter(f"{XS}enumeration")
                if e.get("value")
            }
    return None


def check_schema_compile(versions: tuple[str, ...]) -> list[str]:
    errors: list[str] = []
    for ver in versions:
        xsd_dir = XSD_ROOT / ver
        if not xsd_dir.is_dir():
            errors.append(f"{ver}: missing XSD dir {xsd_dir}")
            continue
        try:
            compile_md_schema(xsd_dir)
            print(f"schema {ver}: OK")
        except etree.XMLSchemaParseError as exc:
            errors.append(f"{ver}: schema compile failed: {exc}")
        except OSError as exc:
            errors.append(f"{ver}: {exc}")
    return errors


def check_admissibility(versions: tuple[str, ...], allow: dict, profile: dict) -> list[str]:
    errors: list[str] = []
    skip_props = {
        e["name"]
        for e in allow.get("exceptions", [])
        if e.get("kind") in {
            "propertyAbsentFromEmptyGolden",
            "propertyNotInXsdYet",
            "manualStripOnly",
        }
        and e.get("name")
    }
    for name, min_v in profile.get("propertyMinVersion", {}).items():
        parts = [int(x) for x in str(min_v).split(".")]
        while len(parts) < 2:
            parts.append(0)
        if parts[0] > 2 or (parts[0] == 2 and parts[1] >= 21):
            skip_props.add(name)

    mobile_skip = {
        e["name"]
        for e in allow.get("exceptions", [])
        if e.get("kind") == "mobileEnumMissingInXsd" and e.get("name")
    }

    xsd_dir = XSD_ROOT / versions[-1]
    decls = _element_decl_names(xsd_dir)
    mobile_enum = _enum_values(xsd_dir, "MobileApplicationFunctionalities")

    for name, min_v in sorted(profile.get("propertyMinVersion", {}).items()):
        if name in skip_props:
            continue
        parts = [int(x) for x in str(min_v).split(".")]
        while len(parts) < 2:
            parts.append(0)
        if parts[0] > 2 or (parts[0] == 2 and parts[1] >= 21):
            continue
        if name not in decls:
            errors.append(
                f"admissibility: property {name!r} (min {min_v}) not declared in XSD {versions[-1]}"
            )

    if mobile_enum is not None:
        for name in sorted(profile.get("mobileFunctionalityMinVersion", {})):
            if name in mobile_skip:
                continue
            if name not in mobile_enum:
                errors.append(
                    f"admissibility: mobile {name!r} missing from XSD enum "
                    f"MobileApplicationFunctionalities ({versions[-1]})"
                )
        for name in profile.get("mobileBaseList", []):
            if name in mobile_skip:
                continue
            if name not in mobile_enum:
                errors.append(
                    f"admissibility: base mobile {name!r} missing from XSD enum "
                    f"({versions[-1]})"
                )
    else:
        print("admissibility: MobileApplicationFunctionalities enum not found (skip mobile checks)")

    if not errors:
        print(f"admissibility vs XSD {versions[-1]}: OK")
    return errors


def _message_allowlisted(message: str, patterns: list[str]) -> bool:
    return any(p in message for p in patterns)


def _is_metadata_object_xml(path: Path) -> bool:
    try:
        head = path.read_bytes()[:4096].decode("utf-8", errors="ignore")
    except OSError:
        return False
    return "<MetaDataObject" in head or ":MetaDataObject" in head


def _iter_document_xml(ver: str, subsets: list[str]) -> list[Path]:
    root = GOLDEN_ROOT / ver
    out: list[Path] = []
    for subset in subsets:
        base = root / subset
        if not base.is_dir():
            continue
        for xml_path in sorted(base.rglob("*.xml")):
            if _is_metadata_object_xml(xml_path):
                out.append(xml_path)
    return out


def check_compatibility_mode_enum_gap(
    versions: tuple[str, ...], allow: dict
) -> list[str]:
    """Wire compatibilityModeEnumIncompleteInXsd: golden values may be outside XSD enum."""
    has_exc = any(
        e.get("kind") == "compatibilityModeEnumIncompleteInXsd"
        for e in allow.get("exceptions", [])
    )
    if not has_exc:
        return [
            "compatibilityMode enum gap: exception kind "
            "compatibilityModeEnumIncompleteInXsd is required but missing from allowlist"
        ]

    errors: list[str] = []
    documented = 0
    for ver in versions:
        xsd_dir = XSD_ROOT / ver
        enum_vals = _enum_values(xsd_dir, "CompatibilityMode")
        if enum_vals is None:
            # Some schema packs nest the type differently; try xcf-enums file via element scan.
            errors.append(f"{ver}: CompatibilityMode simpleType not found in XSD")
            continue
        cfg = GOLDEN_ROOT / ver / "cf-empty-infobase" / "Configuration.xml"
        if not cfg.is_file():
            errors.append(f"{ver}: missing empty Configuration.xml for compat enum check")
            continue
        root = _parse(cfg).getroot()
        for local in ("CompatibilityMode", "ConfigurationExtensionCompatibilityMode"):
            for el in root.iter(f"{MD_NS}{local}"):
                val = (el.text or "").strip()
                if not val:
                    continue
                if val in enum_vals:
                    continue
                # Gap is expected and documented.
                documented += 1
                print(
                    f"compat-enum gap {ver}/{local}={val} "
                    f"(not in XSD enum; allowlisted)"
                )
    if documented == 0:
        # Still OK if platform values happen to be inside enum for these versions.
        print("compat-enum gap check: no out-of-enum golden values (exception retained)")
    else:
        print(f"compat-enum gap check: OK ({documented} documented gaps)")
    return errors


def check_documents(versions: tuple[str, ...], allow: dict) -> list[str]:
    patterns = document_ignore_substrings(allow)
    if not patterns:
        return [
            "document: allowlist exceptions declare no messageSubstrings; "
            "refusing to treat all XSD errors as fatal without an explicit gap catalog"
        ]

    subsets = list(allow.get("documentSubsets") or DEFAULT_DOCUMENT_SUBSETS)
    hard: list[str] = []
    total_files = 0
    allowlisted_files = 0
    clean_files = 0

    for ver in versions:
        xsd_dir = XSD_ROOT / ver
        try:
            schema = compile_md_schema(xsd_dir)
        except etree.XMLSchemaParseError as exc:
            hard.append(f"{ver}: cannot compile schema for document check: {exc}")
            continue

        files = _iter_document_xml(ver, subsets)
        if not files:
            hard.append(f"{ver}: no MetaDataObject XML under subsets {subsets}")
            continue

        ver_clean = 0
        ver_allow = 0
        for xml_path in files:
            total_files += 1
            doc = _parse(xml_path)
            ok = schema.validate(doc)
            if ok:
                clean_files += 1
                ver_clean += 1
                continue
            unexpected = []
            for err in schema.error_log:
                msg = err.message or ""
                if _message_allowlisted(msg, patterns):
                    continue
                unexpected.append(f"L{err.line}: {msg}")
            if unexpected:
                rel = xml_path.relative_to(GOLDEN_ROOT).as_posix()
                hard.append(
                    f"{rel}: unexpected XSD errors:\n  "
                    + "\n  ".join(unexpected[:20])
                )
            else:
                allowlisted_files += 1
                ver_allow += 1

        print(
            f"document {ver}: files={len(files)} "
            f"clean={ver_clean} allowlisted_only={ver_allow}"
        )

    print(
        f"document summary: files={total_files} clean={clean_files} "
        f"allowlisted_only={allowlisted_files} unexpected={len(hard)}"
    )
    return hard


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--mode",
        choices=("all", "schema", "admissibility", "document"),
        default="all",
    )
    args = parser.parse_args()

    if not XSD_ROOT.is_dir():
        print(f"missing {XSD_ROOT}", file=sys.stderr)
        return 1
    allow = _load_json(ALLOWLIST_PATH)
    profile = _load_json(PROFILE_PATH)
    versions = supported_versions(profile)

    errors: list[str] = []
    if args.mode in ("all", "schema"):
        errors.extend(check_schema_compile(versions))
    if args.mode in ("all", "admissibility"):
        errors.extend(check_admissibility(versions, allow, profile))
    if args.mode in ("all", "document"):
        errors.extend(check_compatibility_mode_enum_gap(versions, allow))
        errors.extend(check_documents(versions, allow))

    if errors:
        print("validate_dump_against_xsd: FAIL", file=sys.stderr)
        for e in errors:
            print(e, file=sys.stderr)
        return 1
    print("validate_dump_against_xsd: PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
