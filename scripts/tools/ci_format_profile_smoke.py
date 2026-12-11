#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CI smoke: extract --check, convert/detect, and the PS↔Python convert contract.

Поведенческий контракт convert/repair один: PowerShell
Convert-ConfigDumpXmlToFormatVersion и Python convert_xml_to_format_version.
Оба гоняются на одних и тех же XML; расхождение валит smoke.
На ubuntu-latest нужен pwsh (в образе или шагом Install PowerShell
в .github/workflows/format-profile.yml). Без pwsh/powershell.exe
проверка не пропускается.
"""
from __future__ import annotations

import base64
import difflib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
TOOLS = Path(__file__).resolve().parent
PY_LIB = REPO / "scripts" / "lib" / "python"
PS_LIB = REPO / "scripts" / "lib" / "powershell"
GOLDEN = REPO / "testdata" / "golden" / "format"
ALLOWLIST = REPO / "scripts" / "lib" / "format-profile-allowlist.json"
DEFAULTS_PS1 = PS_LIB / "ConfigDump.Defaults.ps1"
FORMAT_PROFILE_PS1 = PS_LIB / "ConfigDump.FormatProfile.ps1"

# stdout: «CASE<TAB>index<TAB>byteLength» + ровно byteLength байт UTF-8.
# ReadAllText снял бы BOM и разошёлся бы с тем же Unicode-текстом в Python.
_PS_CONVERT_SCRIPT = r"""
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$utf8 = New-Object System.Text.UTF8Encoding $false
. '__DEFAULTS__'
. '__FORMAT_PROFILE__'
$root = '__ROOT__'
$stdout = [Console]::OpenStandardOutput()
$n = __COUNT__
for ($i = 0; $i -lt $n; $i++) {
    $xmlPath = Join-Path $root ("in-{0}.xml" -f $i)
    $verPath = Join-Path $root ("ver-{0}.txt" -f $i)
    $xml = $utf8.GetString([System.IO.File]::ReadAllBytes($xmlPath))
    $ver = $utf8.GetString([System.IO.File]::ReadAllBytes($verPath)).Trim()
    $out = Convert-ConfigDumpXmlToFormatVersion -XmlText $xml -DumpFormatVersion $ver
    if ($out -is [System.Management.Automation.PSObject]) {
        $base = $out.PSObject.BaseObject
        if ($base -is [string]) { $out = $base }
    }
    $out = [string]$out
    $payload = $utf8.GetBytes($out)
    $header = $utf8.GetBytes(("CASE`t{0}`t{1}`n" -f $i, $payload.Length))
    $stdout.Write($header, 0, $header.Length)
    if ($payload.Length -gt 0) {
        $stdout.Write($payload, 0, $payload.Length)
    }
}
$stdout.Flush()
"""


def _run_extract_check() -> None:
    cmd = [sys.executable, str(TOOLS / "extract-format-profile.py"), "--check"]
    print("+", " ".join(cmd))
    subprocess.check_call(cmd, cwd=str(REPO))


def _ensure_import_path() -> None:
    sys.path.insert(0, str(PY_LIB))


def _resolve_powershell() -> str:
    """pwsh на CI; powershell.exe — запасной вариант на Windows."""
    for name in ("pwsh", "pwsh.exe", "powershell.exe", "powershell"):
        found = shutil.which(name)
        if found:
            return found
    windir = os.environ.get("SystemRoot") or os.environ.get("WINDIR")
    if windir:
        candidate = (
            Path(windir) / "System32" / "WindowsPowerShell" / "v1.0" / "powershell.exe"
        )
        if candidate.is_file():
            return str(candidate)
    raise AssertionError(
        "PS↔Python convert contract requires pwsh or powershell.exe. "
        "Ubuntu CI (.github/workflows/format-profile.yml, Install PowerShell) "
        "must provide pwsh before this smoke. The cross-check is not optional."
    )


def _ps_single_quoted(text: str) -> str:
    return text.replace("'", "''")


def _decode_ps_stream(blob: bytes) -> str:
    if not blob:
        return ""
    if blob.startswith(b"\xff\xfe") or (len(blob) > 2 and blob[1] == 0):
        return blob.decode("utf-16-le", errors="replace")
    return blob.decode("utf-8", errors="replace")


def _parse_powershell_cases(blob: bytes, count: int) -> list[str]:
    outs: list[str] = []
    pos = 0
    for expected in range(count):
        nl = blob.find(b"\n", pos)
        if nl < 0:
            raise AssertionError(
                "PowerShell convert stdout ended early at case "
                f"{expected}: {blob[pos : pos + 120]!r}"
            )
        header = blob[pos:nl].decode("ascii", errors="replace")
        parts = header.split("\t")
        if len(parts) != 3 or parts[0] != "CASE":
            raise AssertionError(f"bad PowerShell convert header {header!r}")
        idx = int(parts[1])
        length = int(parts[2])
        if idx != expected:
            raise AssertionError(f"PowerShell convert case order {idx} != {expected}")
        start = nl + 1
        chunk = blob[start : start + length]
        if len(chunk) != length:
            raise AssertionError(
                f"PowerShell convert case {expected} truncated: {len(chunk)} != {length}"
            )
        outs.append(chunk.decode("utf-8"))
        pos = start + length
    if blob[pos:]:
        raise AssertionError(
            f"PowerShell convert stdout has trailing bytes: {blob[pos : pos + 80]!r}"
        )
    return outs


def _powershell_convert_many(cases: list[tuple[str, str]]) -> tuple[str, list[str]]:
    """Dot-source Defaults+FormatProfile and convert each (version, xml)."""
    ps_exe = _resolve_powershell()
    if not DEFAULTS_PS1.is_file() or not FORMAT_PROFILE_PS1.is_file():
        raise AssertionError(f"missing PowerShell format profile scripts under {PS_LIB}")
    with tempfile.TemporaryDirectory(prefix="configdump-convert-contract-") as tmp:
        root = Path(tmp)
        for i, (version, xml_text) in enumerate(cases):
            (root / f"in-{i}.xml").write_bytes(xml_text.encode("utf-8"))
            (root / f"ver-{i}.txt").write_bytes(version.encode("utf-8"))
        script = (
            _PS_CONVERT_SCRIPT.replace("__DEFAULTS__", _ps_single_quoted(str(DEFAULTS_PS1)))
            .replace("__FORMAT_PROFILE__", _ps_single_quoted(str(FORMAT_PROFILE_PS1)))
            .replace("__ROOT__", _ps_single_quoted(str(root)))
            .replace("__COUNT__", str(len(cases)))
        )
        encoded = base64.b64encode(script.encode("utf-16-le")).decode("ascii")
        proc = subprocess.run(
            [
                ps_exe,
                "-NoProfile",
                "-NonInteractive",
                "-ExecutionPolicy",
                "Bypass",
                "-EncodedCommand",
                encoded,
            ],
            cwd=str(REPO),
            stdin=subprocess.DEVNULL,
            capture_output=True,
            timeout=120,
            check=False,
        )
    if proc.returncode != 0:
        err = _decode_ps_stream(proc.stderr).strip()
        out = _decode_ps_stream(proc.stdout).strip()
        detail = (err or out or "no output")[:2000]
        raise AssertionError(
            f"{ps_exe} Convert-ConfigDumpXmlToFormatVersion failed "
            f"(exit {proc.returncode}): {detail}"
        )
    return ps_exe, _parse_powershell_cases(proc.stdout, len(cases))


def _assert_same_convert(label: str, python_out: str, powershell_out: str) -> None:
    if python_out == powershell_out:
        return
    diff = "\n".join(
        difflib.unified_diff(
            python_out.splitlines(),
            powershell_out.splitlines(),
            fromfile="python convert_xml_to_format_version",
            tofile="powershell Convert-ConfigDumpXmlToFormatVersion",
            lineterm="",
        )
    )
    if len(diff) > 4000:
        diff = diff[:4000] + "\n... truncated"
    raise AssertionError(f"{label}: PowerShell and Python convert diverged\n{diff}")


def _profile_compat_pair(profile: dict, version: str) -> tuple[str, str]:
    defaults = (profile.get("defaultsByFormat") or {}).get(version) or {}
    compat = defaults.get("CompatibilityMode")
    ext = defaults.get("ConfigurationExtensionCompatibilityMode")
    if not isinstance(compat, str) or not compat:
        raise AssertionError(f"{version}: defaultsByFormat.CompatibilityMode is missing")
    if not isinstance(ext, str) or not ext:
        raise AssertionError(
            f"{version}: defaultsByFormat.ConfigurationExtensionCompatibilityMode is missing"
        )
    return compat, ext


def _compat_target_version(profile: dict) -> str:
    """Версия с разными дефолтами двух полей, иначе 2.17.

    Пока строки в профиле совпадают, кейс both-newer всё равно подставляет
    каждый ключ в свой элемент. Отдельную политику дополнительно держит
    Configuration.xml: старый CompatibilityMode сохраняется, более новый
    ConfigurationExtensionCompatibilityMode опускается до своего ключа.
    """
    fallback = "2.17"
    saw_fallback = False
    for ver, defaults in (profile.get("defaultsByFormat") or {}).items():
        if not isinstance(defaults, dict):
            continue
        compat = str(defaults.get("CompatibilityMode") or "")
        ext = str(defaults.get("ConfigurationExtensionCompatibilityMode") or "")
        if not compat or not ext:
            continue
        if compat != ext:
            return str(ver)
        if str(ver) == fallback:
            saw_fallback = True
    if not saw_fallback:
        raise AssertionError("format profile has no 2.17 defaults for both CompatibilityMode fields")
    return fallback


def _xml_declaration(xml_text: str) -> str:
    body = xml_text.lstrip("\ufeff")
    match = re.match(r"<\?xml\b[^?]*\?>", body)
    if not match:
        raise AssertionError("fixture XML must start with an XML declaration")
    return match.group(0)


def _assert_declaration_unchanged(source: str, converted: str) -> None:
    decl = _xml_declaration(source)
    body = converted.lstrip("\ufeff")
    if not body.startswith(decl):
        raise AssertionError(f"XML declaration must stay {decl!r}")
    if re.search(r'<\?xml[^?]*version="2\.', body):
        raise AssertionError("XML declaration version must stay 1.0")


def _assert_metadata_version(xml_text: str, version: str) -> None:
    if not re.search(rf'<MetaDataObject\b[^>]*\bversion="{re.escape(version)}"', xml_text):
        raise AssertionError(f"MetaDataObject/@version must become {version}")


def _allowlist() -> dict:
    data = json.loads(ALLOWLIST.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise AssertionError("format-profile-allowlist.json must be an object")
    return data


def _assert_strip_rules_scoped(profile: dict) -> None:
    """propertyMinVersion остаётся картой гейтов; strip идёт только по правилам с родителем."""
    allow = _allowlist()
    ambiguous = allow.get("ambiguousPropertyNames")
    if profile.get("ambiguousPropertyNames") != ambiguous:
        raise AssertionError("ambiguousPropertyNames must be copied from the allowlist into the profile")
    if not isinstance(ambiguous, list) or not all(isinstance(name, str) and name for name in ambiguous):
        raise AssertionError("ambiguousPropertyNames must be a list of non-empty strings")
    rules = profile.get("propertyStripRules")
    if not isinstance(rules, list) or not rules:
        raise AssertionError("propertyStripRules must be a non-empty list")
    versions = profile.get("propertyMinVersion")
    if not isinstance(versions, dict):
        raise AssertionError("propertyMinVersion must stay a name→version map")
    by_name: dict[str, list] = {}
    for rule in rules:
        if not isinstance(rule, dict):
            raise AssertionError("propertyStripRules entries must be objects")
        name = rule.get("name")
        parent = rule.get("parentLocalName")
        role = rule.get("role")
        if not isinstance(name, str) or not name:
            raise AssertionError("strip rule missing name")
        if not isinstance(parent, str) or not parent:
            raise AssertionError(f"{name}: strip rule missing parentLocalName")
        if role not in ("configurationProperty", "objectProperty"):
            raise AssertionError(f"{name}: unexpected strip role {role!r}")
        if rule.get("minVersion") != versions.get(name):
            raise AssertionError(f"{name}: strip minVersion disagrees with propertyMinVersion")
        if role == "configurationProperty":
            if parent != "Properties" or rule.get("ownerLocalName") != "Configuration":
                raise AssertionError(
                    f"{name}: configurationProperty must be scoped to Configuration/Properties"
                )
        elif "ownerLocalName" in rule:
            raise AssertionError(f"{name}: objectProperty rule must not set ownerLocalName")
        by_name.setdefault(name, []).append(rule)
    if set(by_name) != set(versions):
        missing = sorted(set(versions) - set(by_name))
        extra = sorted(set(by_name) - set(versions))
        raise AssertionError(
            f"strip rules must cover propertyMinVersion exactly; missing={missing} extra={extra}"
        )
    for amb in ambiguous:
        amb_rules = by_name.get(amb) or []
        if not amb_rules or any(not rule.get("ownerLocalName") for rule in amb_rules):
            raise AssertionError(f"{amb} must not be stripped without ownerLocalName")
    trm_parents = {rule["parentLocalName"] for rule in by_name["TypeReductionMode"]}
    if trm_parents != {"Properties", "StandardAttribute"}:
        raise AssertionError(
            f"TypeReductionMode parents must be Properties and StandardAttribute, got {trm_parents}"
        )
    use = by_name["UseOneCommand"]
    if (
        len(use) != 1
        or use[0]["role"] != "objectProperty"
        or use[0]["parentLocalName"] != "Properties"
    ):
        raise AssertionError("UseOneCommand must be an object property under Properties")
    mobile = profile.get("mobileStripRules")
    if not isinstance(mobile, list):
        raise AssertionError("mobileStripRules must be a list")
    mobile_versions = profile.get("mobileFunctionalityMinVersion")
    if not isinstance(mobile_versions, dict):
        raise AssertionError("mobileFunctionalityMinVersion must stay a name→version map")
    scope = allow.get("mobileStripScope")
    if not isinstance(scope, dict):
        raise AssertionError("mobileStripScope must be an object in the allowlist")
    mobile_parent = scope.get("parentLocalName")
    mobile_owner = scope.get("ownerLocalName")
    if not isinstance(mobile_parent, str) or not mobile_parent:
        raise AssertionError("mobileStripScope.parentLocalName is required")
    if not isinstance(mobile_owner, str) or not mobile_owner:
        raise AssertionError("mobileStripScope.ownerLocalName is required")
    mobile_names: list[str] = []
    for rule in mobile:
        if not isinstance(rule, dict):
            raise AssertionError("mobileStripRules entries must be objects")
        if rule.get("role") != "mobileFunctionality":
            raise AssertionError(f"mobile rule must be functionality-scoped: {rule}")
        if rule.get("parentLocalName") != mobile_parent or rule.get("ownerLocalName") != mobile_owner:
            raise AssertionError(f"mobile rule must use mobileStripScope: {rule}")
        if rule.get("minVersion") != mobile_versions.get(rule.get("name")):
            raise AssertionError("mobile strip minVersion disagrees with mobileFunctionalityMinVersion")
        mobile_names.append(str(rule.get("name")))
    if set(mobile_names) != set(mobile_versions):
        raise AssertionError("mobileStripRules must cover mobileFunctionalityMinVersion exactly")


# Целевой формат ниже min-version: снимается только элемент в своём scope.
_SCOPED_HOMONYM_XML = """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" xmlns:app="http://v8.1c.ru/8.2/managed-application/core" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" version="2.21">
	<Configuration uuid="11111111-1111-1111-1111-111111111111">
		<Properties>
			<Name>Конфигурация</Name>
			<Caption>CFG_CAPTION</Caption>
			<ShortCaption>CFG_SHORT</ShortCaption>
			<ClientApplicationTheme>CFG_THEME</ClientApplicationTheme>
		</Properties>
		<UsedMobileApplicationFunctionalities>
			<app:functionality>
				<app:functionality>SpeechToText</app:functionality>
				<app:use>false</app:use>
			</app:functionality>
		</UsedMobileApplicationFunctionalities>
	</Configuration>
	<Catalog uuid="22222222-2222-2222-2222-222222222222">
		<Properties>
			<Name>Товары</Name>
			<Caption>CATALOG_CAPTION</Caption>
			<UseOneCommand>false</UseOneCommand>
			<TypeReductionMode>TransformValues</TypeReductionMode>
		</Properties>
		<Button name="Кнопка">
			<Caption>BTN_CAPTION</Caption>
			<ShortCaption>BTN_SHORT</ShortCaption>
			<ClientApplicationTheme>KEEP_THEME</ClientApplicationTheme>
		</Button>
	</Catalog>
	<xr:StandardAttribute name="Posted">
		<xr:LinkByType/>
		<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
	</xr:StandardAttribute>
	<Chart>
		<TypeReductionMode>KEEP_TRM</TypeReductionMode>
		<UseOneCommand>true</UseOneCommand>
	</Chart>
	<!-- MOBILE_IN_COMMENT <app:functionality><app:functionality>SpeechToText</app:functionality><app:use>false</app:use></app:functionality> -->
	<![CDATA[MOBILE_IN_CDATA SpeechToText]]>
	<?pi MOBILE_IN_PI SpeechToText?>
	<Other>
		<app:functionality>
			<app:functionality>SpeechToText</app:functionality>
			<app:use>KEEP_OUTSIDE_MOBILE</app:use>
		</app:functionality>
	</Other>
	<Note>
		<SpeechToText>KEEP_STT</SpeechToText>
	</Note>
</MetaDataObject>
"""

# Уже целевая версия, но в файле есть омонимы Caption/ClientApplicationTheme.
_HOMONYM_ONLY_XML = """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.20">
	<Catalog>
		<Properties>
			<Name>Товары</Name>
		</Properties>
		<Button name="Кнопка">
			<Caption>BTN_CAPTION</Caption>
			<ClientApplicationTheme>KEEP_THEME</ClientApplicationTheme>
		</Button>
	</Catalog>
</MetaDataObject>
"""


def _assert_scoped_homonym_downgrade(converted: str) -> None:
    for gone in (
        "CFG_CAPTION",
        "CFG_SHORT",
        "CFG_THEME",
        "<UseOneCommand>false</UseOneCommand>",
        "<TypeReductionMode>TransformValues</TypeReductionMode>",
        "xr:TypeReductionMode",
    ):
        if gone in converted:
            raise AssertionError(f"scoped strip must remove {gone}")
    for kept in (
        "CATALOG_CAPTION",
        "BTN_CAPTION",
        "BTN_SHORT",
        "KEEP_THEME",
        "<TypeReductionMode>KEEP_TRM</TypeReductionMode>",
        "<UseOneCommand>true</UseOneCommand>",
        "<SpeechToText>KEEP_STT</SpeechToText>",
        "<Name>Конфигурация</Name>",
        "<Name>Товары</Name>",
        "MOBILE_IN_COMMENT",
        "MOBILE_IN_CDATA",
        "MOBILE_IN_PI",
        "KEEP_OUTSIDE_MOBILE",
    ):
        if kept not in converted:
            raise AssertionError(f"homonym or unrelated node must remain: {kept}")
    start = converted.find("<UsedMobileApplicationFunctionalities>")
    end = converted.find("</UsedMobileApplicationFunctionalities>")
    if start < 0 or end < start:
        raise AssertionError("UsedMobileApplicationFunctionalities must stay")
    if "SpeechToText" in converted[start:end]:
        raise AssertionError(
            "mobile functionality inside UsedMobileApplicationFunctionalities must be stripped"
        )
    if converted.count("<TypeReductionMode>") != 1:
        raise AssertionError("only the TypeReductionMode homonym outside Properties/StandardAttribute must remain")


def _assert_homonym_only_kept(source: str, converted: str, version: str) -> None:
    if "BTN_CAPTION" not in converted or "KEEP_THEME" not in converted:
        raise AssertionError("Caption/ClientApplicationTheme homonyms must stay")
    if "<Caption>" not in converted or "<ClientApplicationTheme>" not in converted:
        raise AssertionError("homonym elements must stay when the file is converted")
    _assert_metadata_version(converted, version)
    _assert_declaration_unchanged(source, converted)


def _smoke_ps_python_convert_contract(profile: dict, sub_220: str) -> None:
    from configdump.layout import (  # noqa: WPS433
        compatibility_modes_for_format,
        convert_xml_to_format_version,
    )

    target = _compat_target_version(profile)
    for ver in ("2.13", "2.17", target):
        if compatibility_modes_for_format(ver) != _profile_compat_pair(profile, ver):
            raise AssertionError(
                f"compatibility_modes_for_format({ver}) must return the two profile keys separately"
            )
    compat_217, ext_217 = _profile_compat_pair(profile, "2.17")
    compat_213, ext_213 = _profile_compat_pair(profile, "2.13")
    compat_target, ext_target = _profile_compat_pair(profile, target)

    decl_10 = '<?xml version="1.0"?>'
    use_one = (
        decl_10 + "\n"
        '<MetaDataObject version="2.20">\n'
        "<Properties>\n"
        "<UseOneCommand>false</UseOneCommand>\n"
        "</Properties>\n"
        "</MetaDataObject>\n"
    )
    keep_and_cap = (
        decl_10 + "\n"
        '<MetaDataObject version="2.20">'
        "<CompatibilityMode>Version8_3_14</CompatibilityMode>"
        "<ConfigurationExtensionCompatibilityMode>Version8_3_25</ConfigurationExtensionCompatibilityMode>"
        "</MetaDataObject>"
    )
    both_newer = (
        decl_10 + "\n"
        '<MetaDataObject version="2.20">'
        "<CompatibilityMode>Version8_5_99</CompatibilityMode>"
        "<ConfigurationExtensionCompatibilityMode>Version8_5_1</ConfigurationExtensionCompatibilityMode>"
        "</MetaDataObject>"
    )
    cfg_path = GOLDEN / "2.20" / "cf-bare-objects" / "Configuration.xml"
    cfg_220 = cfg_path.read_text(encoding="utf-8")
    if "<CompatibilityMode>Version8_3_12</CompatibilityMode>" not in cfg_220:
        raise AssertionError("Configuration.xml fixture must keep CompatibilityMode older than 2.13")
    if (
        "<ConfigurationExtensionCompatibilityMode>Version8_3_27</ConfigurationExtensionCompatibilityMode>"
        not in cfg_220
    ):
        raise AssertionError(
            "Configuration.xml fixture must keep ConfigurationExtensionCompatibilityMode newer than 2.13"
        )

    cases: list[tuple[str, str, str]] = [
        ("identity 2.20", "2.20", sub_220),
        ("strip UseOneCommand golden to 2.13", "2.13", sub_220),
        ("strip UseOneCommand <?xml version=\"1.0\"?> to 2.13", "2.13", use_one),
        ("compat keep older and cap newer to 2.17", "2.17", keep_and_cap),
        (f"compat both newer than {target} defaults", target, both_newer),
        ("real Configuration.xml 2.20 to 2.13", "2.13", cfg_220),
        ("scoped homonym downgrade to 2.13", "2.13", _SCOPED_HOMONYM_XML),
        ("homonym-only already 2.20", "2.20", _HOMONYM_ONLY_XML),
        ("homonym-only stamp to 2.13 keeps caption", "2.13", _HOMONYM_ONLY_XML),
    ]
    py_outs = [convert_xml_to_format_version(xml, ver) for _, ver, xml in cases]
    ps_exe, ps_outs = _powershell_convert_many([(ver, xml) for _, ver, xml in cases])

    for (label, _ver, _xml), py_out, ps_out in zip(cases, py_outs, ps_outs):
        _assert_same_convert(label, py_out, ps_out)

    identity, golden_213, decl_213, capped_217, both_out, cfg_213 = py_outs[:6]
    by_label = {label: out for (label, _ver, _xml), out in zip(cases, py_outs)}
    if identity != sub_220:
        raise AssertionError("already-correct 2.20 XML must stay equal text")
    if "UseOneCommand" not in identity:
        raise AssertionError("identity 2.20 must keep UseOneCommand")

    for label, source, converted in (
        ("golden subsystem", sub_220, golden_213),
        ('<?xml version="1.0"?> fixture', use_one, decl_213),
    ):
        if "UseOneCommand" in converted:
            raise AssertionError(f"{label}: UseOneCommand must be stripped for target 2.13")
        _assert_metadata_version(converted, "2.13")
        _assert_declaration_unchanged(source, converted)
    if decl_10 not in decl_213:
        raise AssertionError('<?xml version="1.0"?> must stay untouched')

    if "<CompatibilityMode>Version8_3_14</CompatibilityMode>" not in capped_217:
        raise AssertionError("older CompatibilityMode must be kept")
    if f"<CompatibilityMode>{compat_217}</CompatibilityMode>" in capped_217:
        raise AssertionError("older CompatibilityMode must not be replaced with the 2.17 default")
    if (
        f"<ConfigurationExtensionCompatibilityMode>{ext_217}</ConfigurationExtensionCompatibilityMode>"
        not in capped_217
    ):
        raise AssertionError(
            "newer ConfigurationExtensionCompatibilityMode must cap to profile "
            f"defaults[2.17].ConfigurationExtensionCompatibilityMode={ext_217!r}, "
            f"not CompatibilityMode={compat_217!r}"
        )
    _assert_declaration_unchanged(keep_and_cap, capped_217)
    _assert_metadata_version(capped_217, "2.17")

    if f"<CompatibilityMode>{compat_target}</CompatibilityMode>" not in both_out:
        raise AssertionError(
            "CompatibilityMode must cap to its own profile default "
            f"defaults[{target}].CompatibilityMode={compat_target!r}"
        )
    if (
        f"<ConfigurationExtensionCompatibilityMode>{ext_target}</ConfigurationExtensionCompatibilityMode>"
        not in both_out
    ):
        raise AssertionError(
            "ConfigurationExtensionCompatibilityMode must cap to its own profile default "
            f"defaults[{target}].ConfigurationExtensionCompatibilityMode={ext_target!r}"
        )
    for source in ("Version8_5_99", "Version8_5_1"):
        if source not in (compat_target, ext_target) and source in both_out:
            raise AssertionError(f"newer mode {source} must be replaced from profile defaults")
    _assert_declaration_unchanged(both_newer, both_out)
    _assert_metadata_version(both_out, target)

    if "<CompatibilityMode>Version8_3_12</CompatibilityMode>" not in cfg_213:
        raise AssertionError("older CompatibilityMode in Configuration.xml must be kept")
    if f"<CompatibilityMode>{compat_213}</CompatibilityMode>" in cfg_213:
        raise AssertionError(
            "Configuration.xml CompatibilityMode must not be overwritten with the 2.13 default"
        )
    if (
        f"<ConfigurationExtensionCompatibilityMode>{ext_213}</ConfigurationExtensionCompatibilityMode>"
        not in cfg_213
    ):
        raise AssertionError(
            "Configuration.xml extension mode must cap to profile "
            f"defaults[2.13].ConfigurationExtensionCompatibilityMode={ext_213!r}"
        )
    if "SpeechToText" in cfg_213:
        raise AssertionError("SpeechToText must be stripped for target 2.13")
    if "Videoconferences" in cfg_213:
        raise AssertionError("Videoconferences must be stripped for target 2.13")
    if "<app:functionality>Biometrics</app:functionality>" not in cfg_213:
        raise AssertionError("base mobile functionality Biometrics must stay for target 2.13")
    if "<DatabaseTablespacesUseMode>" in cfg_213:
        raise AssertionError("DatabaseTablespacesUseMode must be stripped for target 2.13")
    if "DefaultReportAppearanceTemplate" in cfg_213:
        raise AssertionError("DefaultReportAppearanceTemplate must be stripped for target 2.13")
    _assert_declaration_unchanged(cfg_220, cfg_213)
    scoped = by_label["scoped homonym downgrade to 2.13"]
    _assert_scoped_homonym_downgrade(scoped)
    _assert_declaration_unchanged(_SCOPED_HOMONYM_XML, scoped)
    _assert_metadata_version(scoped, "2.13")
    if by_label["homonym-only already 2.20"] != _HOMONYM_ONLY_XML:
        raise AssertionError("homonym-only 2.20 XML must stay unchanged")
    _assert_homonym_only_kept(
        _HOMONYM_ONLY_XML,
        by_label["homonym-only stamp to 2.13 keeps caption"],
        "2.13",
    )
    _assert_metadata_version(cfg_213, "2.13")

    relation = "distinct" if compat_target != ext_target else "equal strings, separate keys"
    print(
        "smoke PS↔Python convert: OK via "
        f"{Path(ps_exe).name} ({len(cases)} fixtures, {target} compat defaults: {relation})"
    )


def _smoke_detect_and_convert() -> None:
    from configdump.layout import (  # noqa: WPS433
        convert_xml_to_format_version,
        detect_dump_format_version,
        format_version_from_xml_head,
        load_format_profile,
    )

    profile = load_format_profile()
    versions = profile.get("supportedVersions")
    assert isinstance(versions, list) and versions
    assert profile["supportedRange"]["min"] == "2.13"
    assert profile["supportedRange"]["max"] == "2.20"
    assert versions[0] == profile["supportedRange"]["min"]
    assert versions[-1] == profile["supportedRange"]["max"]
    minors = profile.get("platformMinorByFormat") or {}
    assert set(minors) == set(versions)
    for ver in versions:
        assert minors[ver] == int(ver.split(".")[1]) + 7
    assert profile["propertyMinVersion"]["UseOneCommand"] == "2.14"
    assert profile["propertyMinVersion"]["Caption"] == "2.21"
    assert "SpeechToText" in profile["mobileFunctionalityMinVersion"]
    _assert_strip_rules_scoped(profile)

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
    homonym_same = convert_xml_to_format_version(_HOMONYM_ONLY_XML, "2.20")
    if homonym_same is not _HOMONYM_ONLY_XML:
        raise AssertionError(
            "2.20 file with Caption homonyms outside Configuration must early-exit as the same object"
        )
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
    _smoke_ps_python_convert_contract(profile, sub_220)


_PS_GUARD_SCRIPT = r"""
$ErrorActionPreference = 'Stop'
. '__DEFAULTS__'
if (-not (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion '2.20' -PropertyName 'NoSuchProperty')) {
    throw 'unknown property must stay allowed when propertyMinVersion is non-empty'
}
$versions = @('2.4','2.5','2.6','2.7','2.8','2.9','2.9.1','2.10','2.11','2.12','2.21','2.3','3.0')
foreach ($v in $versions) {
    $m = Get-ConfigDumpCompatibilityModeForFormatVersion -DumpFormatVersion $v
    Write-Output ("COMPAT`t{0}`t{1}" -f $v, $m)
}
function Assert-MapThrows([scriptblock]$Body, [string]$Needle) {
    $threw = $false
    try { & $Body | Out-Null } catch {
        $threw = $true
        $msg = [string]$_.Exception.Message
        if ($msg -notlike ('*' + $Needle + '*')) {
            throw ("throw message must mention {0}: {1}" -f $Needle, $msg)
        }
    }
    if (-not $threw) { throw ("expected throw mentioning " + $Needle) }
}
$saved = $script:ConfigDumpFormatProfileData
try {
    $script:ConfigDumpFormatProfileData = [pscustomobject]@{
        propertyMinVersion = [pscustomobject]@{}
        mobileFunctionalityMinVersion = [pscustomobject]@{ SpeechToText = '2.17' }
    }
    Assert-MapThrows { Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion '2.20' -PropertyName 'NoSuch' } 'propertyMinVersion'
    $script:ConfigDumpFormatProfileData = [pscustomobject]@{
        mobileFunctionalityMinVersion = [pscustomobject]@{ SpeechToText = '2.17' }
    }
    Assert-MapThrows { Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion '2.13' -PropertyName 'UseOneCommand' } 'propertyMinVersion'
    $script:ConfigDumpFormatProfileData = [pscustomobject]@{
        propertyMinVersion = [pscustomobject]@{ UseOneCommand = '2.14' }
        mobileFunctionalityMinVersion = [pscustomobject]@{}
    }
    Assert-MapThrows { Test-ConfigDumpFormatAllowsMobileFunctionality -DumpFormatVersion '2.20' -FunctionalityName 'NoSuch' } 'mobileFunctionalityMinVersion'
} finally {
    $script:ConfigDumpFormatProfileData = $saved
}
Write-Output 'GUARDS_OK'
"""


def _assert_python_empty_property_map() -> None:
    import configdump.layout as layout

    raw = json.loads((REPO / "scripts" / "lib" / "format-profile.json").read_text(encoding="utf-8"))
    raw["propertyMinVersion"] = {}
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "format-profile.json"
        path.write_text(json.dumps(raw), encoding="utf-8")
        old = layout.FORMAT_PROFILE_PATH
        try:
            layout.FORMAT_PROFILE_PATH = path
            layout.load_format_profile.cache_clear()
            try:
                layout.format_allows_property("2.20", "Anything")
            except ValueError as exc:
                if "propertyMinVersion" not in str(exc):
                    raise AssertionError(
                        f"empty map error must name propertyMinVersion: {exc}"
                    ) from exc
            else:
                raise AssertionError("empty propertyMinVersion must throw")
        finally:
            layout.FORMAT_PROFILE_PATH = old
            layout.load_format_profile.cache_clear()


def _smoke_ps_guards() -> None:
    """Пустые карты гейтов и CompatibilityMode вне реестра: PS и Python совпадают."""
    from configdump.layout import compatibility_modes_for_format

    _assert_python_empty_property_map()
    ps_exe = _resolve_powershell()
    script = _PS_GUARD_SCRIPT.replace("__DEFAULTS__", _ps_single_quoted(str(DEFAULTS_PS1)))
    encoded = base64.b64encode(script.encode("utf-16-le")).decode("ascii")
    proc = subprocess.run(
        [
            ps_exe,
            "-NoProfile",
            "-NonInteractive",
            "-ExecutionPolicy",
            "Bypass",
            "-EncodedCommand",
            encoded,
        ],
        cwd=str(REPO),
        stdin=subprocess.DEVNULL,
        capture_output=True,
        timeout=120,
        check=False,
    )
    if proc.returncode != 0:
        err = _decode_ps_stream(proc.stderr).strip()
        out = _decode_ps_stream(proc.stdout).strip()
        detail = (err or out or "no output")[:2000]
        raise AssertionError(f"{ps_exe} format guards failed (exit {proc.returncode}): {detail}")
    text = _decode_ps_stream(proc.stdout)
    if "GUARDS_OK" not in text:
        raise AssertionError(f"PowerShell guards did not finish: {text[:1000]}")
    compared = 0
    for line in text.splitlines():
        if not line.startswith("COMPAT\t"):
            continue
        _tag, ver, mode = line.split("\t")
        pair = compatibility_modes_for_format(ver)
        if pair != (mode, mode):
            raise AssertionError(
                f"compatibility_modes_for_format({ver}) {pair} != PowerShell {mode}"
            )
        compared += 1
    if compared != 13:
        raise AssertionError(f"expected 13 compatibility versions from PowerShell, got {compared}")
    print(f"smoke compat outside registry + empty maps: OK ({compared} versions)")


def main() -> int:
    _run_extract_check()
    _ensure_import_path()
    _smoke_detect_and_convert()
    _smoke_ps_guards()
    print("ci_format_profile_smoke: PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
