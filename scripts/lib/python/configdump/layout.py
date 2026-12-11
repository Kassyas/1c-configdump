# -*- coding: utf-8 -*-
"""Пути пакета и профили формата XML-выгрузки (из format-profile.json)."""
from __future__ import annotations

import json
import re
from functools import lru_cache
from pathlib import Path

PACKAGE_DIR = Path(__file__).resolve().parent
# configdump -> python -> lib -> scripts
SCRIPTS_DIR = PACKAGE_DIR.parents[2]
LIB_DIR = PACKAGE_DIR.parents[1]
PYTHON_LIB_DIR = PACKAGE_DIR.parent

FORMAT_PROFILE_PATH = LIB_DIR / "format-profile.json"

# Имена корней выгрузки по умолчанию (переопределяются CLI/настройками).
DEFAULT_MAIN_CONFIG_ROOT = "Конфигурация"
DEFAULT_EXTENSION_ROOT = "Расширение"

_ELEMENT_RE_TMPL = (
    r"(?s)\r?\n?[ \t]*<(?:[A-Za-z0-9_]+:)?{name}(?:\s[^>]*)?(?:/>|>.*?</(?:[A-Za-z0-9_]+:)?{name}>)"
)
_MOBILE_BLOCK_RE_TMPL = (
    r"(?s)\r?\n?[ \t]*<(?:[A-Za-z0-9_]+:)?functionality>\s*"
    r"<(?:[A-Za-z0-9_]+:)?functionality>\s*{name}\s*</(?:[A-Za-z0-9_]+:)?functionality>\s*"
    r"<(?:[A-Za-z0-9_]+:)?use>[^<]*</(?:[A-Za-z0-9_]+:)?use>\s*"
    r"</(?:[A-Za-z0-9_]+:)?functionality>"
)
_XML_ATTR_VERSION_RE = re.compile(
    r'(?<!<\?xml )(\bversion=")([0-9]+(?:\.[0-9]+){1,2})(")'
)
_META_VERSION_RE = re.compile(
    r'<(?:MetaDataObject|ConfigDumpInfo|PredefinedData)\b[^>]*\bversion="([0-9]+(?:\.[0-9]+){1,2})"'
)
_ANY_NON_XML_DECL_VERSION_RE = re.compile(
    r'(?<!<\?xml )version="([0-9]+(?:\.[0-9]+){1,2})"'
)


@lru_cache(maxsize=1)
def load_format_profile() -> dict:
    if not FORMAT_PROFILE_PATH.is_file():
        raise FileNotFoundError(
            f"format-profile.json not found: {FORMAT_PROFILE_PATH} "
            "(run scripts/tools/extract-format-profile.py)"
        )
    return json.loads(FORMAT_PROFILE_PATH.read_text(encoding="utf-8"))


def _profile() -> dict:
    return load_format_profile()


def _parse_format_version(ver: str) -> tuple[int, int, int]:
    parts = [int(x) for x in ver.split(".")]
    while len(parts) < 3:
        parts.append(0)
    return parts[0], parts[1], parts[2]


def format_version_at_least(current: str, minimum: str) -> bool:
    return _parse_format_version(current.strip()) >= _parse_format_version(minimum.strip())


SUPPORTED_DUMP_FORMAT_MIN = "2.13"
SUPPORTED_DUMP_FORMAT_MAX = "2.20"
DEFAULT_DUMP_FORMAT_VERSION = "2.20"
FORMAT_PROPERTY_MIN_VERSION: dict[str, str] = {}
FORMAT_MOBILE_FUNCTIONALITY_MIN_VERSION: dict[str, str] = {}


def _refresh_public_constants() -> None:
    global SUPPORTED_DUMP_FORMAT_MIN, SUPPORTED_DUMP_FORMAT_MAX, DEFAULT_DUMP_FORMAT_VERSION
    global FORMAT_PROPERTY_MIN_VERSION, FORMAT_MOBILE_FUNCTIONALITY_MIN_VERSION
    p = _profile()
    SUPPORTED_DUMP_FORMAT_MIN = p["supportedRange"]["min"]
    SUPPORTED_DUMP_FORMAT_MAX = p["supportedRange"]["max"]
    DEFAULT_DUMP_FORMAT_VERSION = SUPPORTED_DUMP_FORMAT_MAX
    FORMAT_PROPERTY_MIN_VERSION = dict(p["propertyMinVersion"])
    FORMAT_MOBILE_FUNCTIONALITY_MIN_VERSION = dict(p["mobileFunctionalityMinVersion"])
    plan_fn = globals().get("_conversion_plan")
    cache_clear = getattr(plan_fn, "cache_clear", None)
    if cache_clear is not None:
        cache_clear()


try:
    _refresh_public_constants()
except FileNotFoundError:
    # Allow import during bootstrap before first extract; callers will fail clearly later.
    pass


def format_version_supported(dump_format_version: str) -> bool:
    return format_version_at_least(
        dump_format_version, SUPPORTED_DUMP_FORMAT_MIN
    ) and format_version_at_least(SUPPORTED_DUMP_FORMAT_MAX, dump_format_version)


def format_allows_property(dump_format_version: str, property_name: str) -> bool:
    minimum = FORMAT_PROPERTY_MIN_VERSION.get(property_name)
    if not minimum:
        return True
    return format_version_at_least(dump_format_version, minimum)


def format_allows_mobile_functionality(
    dump_format_version: str, functionality_name: str
) -> bool:
    minimum = FORMAT_MOBILE_FUNCTIONALITY_MIN_VERSION.get(functionality_name)
    if not minimum:
        return True
    return format_version_at_least(dump_format_version, minimum)


def compatibility_modes_for_format(dump_format_version: str) -> tuple[str, str]:
    """Пара (CompatibilityMode, ConfigurationExtensionCompatibilityMode), как в PS-профиле."""
    fmt = dump_format_version.strip()
    p = _profile()
    defaults = (p.get("defaultsByFormat") or {}).get(fmt) or {}
    compat = str(defaults.get("CompatibilityMode") or "")
    ext = str(defaults.get("ConfigurationExtensionCompatibilityMode") or "")
    if not compat:
        if format_version_at_least(fmt, "2.21"):
            compat = "Version8_5_1"
        else:
            minor = (p.get("platformMinorByFormat") or {}).get(fmt, 27)
            compat = f"Version8_3_{minor}"
    if not ext:
        ext = compat
    return compat, ext


def compatibility_mode_for_format(dump_format_version: str) -> str:
    return compatibility_modes_for_format(dump_format_version)[0]


def _compatibility_mode_rank(mode: str) -> int:
    if not mode:
        return -1
    m = re.match(r"(?i)^Version8_5_(\d+)$", mode.strip())
    if m:
        return 500 + int(m.group(1))
    m = re.match(r"(?i)^Version8_3_(\d+)$", mode.strip())
    if m:
        return int(m.group(1))
    return -1


def format_version_from_xml_head(xml_head: str) -> str:
    """Достаёт version= корня выгрузки (не <?xml version="1.0"?>)."""
    if not xml_head:
        return ""
    m = _META_VERSION_RE.search(xml_head)
    if m:
        return m.group(1)
    for m in _ANY_NON_XML_DECL_VERSION_RE.finditer(xml_head):
        v = m.group(1)
        if v != "1.0":
            return v
    return ""


def detect_dump_format_version(dump_root: Path, max_files: int = 40) -> str:
    """Наиболее частый MetaDataObject/@version в XML выгрузки; иначе DEFAULT."""
    if not dump_root.is_dir():
        return DEFAULT_DUMP_FORMAT_VERSION
    counts: dict[str, int] = {}
    n = 0
    for xml_path in dump_root.rglob("*.xml"):
        if n >= max_files:
            break
        n += 1
        try:
            head = xml_path.read_bytes()[:4096].decode("utf-8", errors="ignore")
        except OSError:
            continue
        v = format_version_from_xml_head(head)
        if not v:
            continue
        counts[v] = counts.get(v, 0) + 1
    if not counts:
        return DEFAULT_DUMP_FORMAT_VERSION
    return max(counts.items(), key=lambda kv: kv[1])[0]


def standard_attribute_type_reduction_line(dump_format_version: str) -> str:
    if format_allows_property(dump_format_version, "TypeReductionMode"):
        return "\t\t\t\t\t<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>\n"
    return ""


def _is_format_version_token(val: str) -> bool:
    parts = val.split(".")
    if not 2 <= len(parts) <= 3:
        return False
    return all(part.isascii() and part.isdigit() for part in parts)


def _stamps_already_target(xml_text: str, target: str) -> bool:
    """Есть штамп version= кроме <?xml …>, и каждый такой токен уже равен цели."""
    needle = 'version="'
    decl = "<?xml "
    idx = 0
    found = False
    while True:
        i = xml_text.find(needle, idx)
        if i < 0:
            break
        is_decl = i >= len(decl) and xml_text[i - len(decl) : i] == decl
        end = xml_text.find('"', i + len(needle))
        if end < 0:
            return False
        val = xml_text[i + len(needle) : end]
        idx = end + 1
        if is_decl:
            continue
        if not _is_format_version_token(val):
            continue
        if val != target:
            return False
        found = True
    return found


def _compat_needs_lowering(xml_text: str, plan: dict) -> bool:
    ext_rank = plan["ext_rank"]
    if "<ConfigurationExtensionCompatibilityMode>" in xml_text and ext_rank >= 0:
        for match in plan["ext_re"].finditer(xml_text):
            cur = _compatibility_mode_rank(match.group(2).strip())
            if cur > ext_rank:
                return True
    compat_rank = plan["compat_rank"]
    if "<CompatibilityMode>" in xml_text and compat_rank >= 0:
        for match in plan["compat_re"].finditer(xml_text):
            cur = _compatibility_mode_rank(match.group(2).strip())
            if cur > compat_rank:
                return True
    return False


def _cap_compat_element(
    text: str, pattern: re.Pattern[str], target_mode: str, target_rank: int
) -> str:
    if target_rank < 0:
        return text

    def _repl(match: re.Match[str]) -> str:
        cur_rank = _compatibility_mode_rank(match.group(2).strip())
        if cur_rank > target_rank:
            return f"{match.group(1)}{target_mode}{match.group(3)}"
        return match.group(0)

    return pattern.sub(_repl, text)


@lru_cache(maxsize=32)
def _conversion_plan(ver: str) -> dict:
    """Один план на версию: имена к вырезанию, оба CompatibilityMode, скомпилированные regex."""
    strip_names: list[str] = []
    prop_strips: list[tuple[str, re.Pattern[str]]] = []
    for prop, minimum in FORMAT_PROPERTY_MIN_VERSION.items():
        if format_version_at_least(ver, minimum):
            continue
        strip_names.append(prop)
        prop_strips.append(
            (prop, re.compile(_ELEMENT_RE_TMPL.format(name=re.escape(prop))))
        )
    mobile_strips: list[tuple[str, re.Pattern[str], re.Pattern[str]]] = []
    for name, minimum in FORMAT_MOBILE_FUNCTIONALITY_MIN_VERSION.items():
        if format_version_at_least(ver, minimum):
            continue
        strip_names.append(name)
        mobile_strips.append(
            (
                name,
                re.compile(_MOBILE_BLOCK_RE_TMPL.format(name=re.escape(name))),
                re.compile(_ELEMENT_RE_TMPL.format(name=re.escape(name))),
            )
        )
    compat, ext = compatibility_modes_for_format(ver)
    return {
        "ver": ver,
        "strip_names": tuple(strip_names),
        "prop_strips": tuple(prop_strips),
        "mobile_strips": tuple(mobile_strips),
        "compat_mode": compat,
        "ext_mode": ext,
        "compat_rank": _compatibility_mode_rank(compat),
        "ext_rank": _compatibility_mode_rank(ext),
        "ext_re": re.compile(
            r"(?s)(<ConfigurationExtensionCompatibilityMode>)([^<]*)(</ConfigurationExtensionCompatibilityMode>)"
        ),
        "compat_re": re.compile(r"(?s)(<CompatibilityMode>)([^<]*)(</CompatibilityMode>)"),
    }


def _xml_already_at_format_plan(xml_text: str, plan: dict) -> bool:
    if not _stamps_already_target(xml_text, plan["ver"]):
        return False
    if any(name in xml_text for name in plan["strip_names"]):
        return False
    if _compat_needs_lowering(xml_text, plan):
        return False
    return True


# Контракт convert/repair один с Convert-ConfigDumpXmlToFormatVersion.
# Расхождение PS↔Python ловит scripts/tools/ci_format_profile_smoke.py.
def convert_xml_to_format_version(xml_text: str, dump_format_version: str) -> str:
    """Привести XML к профилю формата (штамп, свойства, mobile, CompatibilityMode).

    Уже целевой текст возвращается тем же объектом, без прогона regex.
    """
    plan = _conversion_plan(dump_format_version.strip())
    if _xml_already_at_format_plan(xml_text, plan):
        return xml_text
    text = xml_text
    for name, rx in plan["prop_strips"]:
        if name not in text:
            continue
        text = rx.sub("", text)
    for name, block_rx, elem_rx in plan["mobile_strips"]:
        if name not in text:
            continue
        text = block_rx.sub("", text)
        if name in text:
            text = elem_rx.sub("", text)
    if "<ConfigurationExtensionCompatibilityMode>" in text:
        text = _cap_compat_element(text, plan["ext_re"], plan["ext_mode"], plan["ext_rank"])
    if "<CompatibilityMode>" in text:
        text = _cap_compat_element(text, plan["compat_re"], plan["compat_mode"], plan["compat_rank"])
    if 'version="' in text:
        text = _XML_ATTR_VERSION_RE.sub(rf"\g<1>{plan['ver']}\g<3>", text)
    return text
