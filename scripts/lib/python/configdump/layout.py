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

# Контракт с PowerShell: тот же разбор тегов, что Get-ConfigDumpXmlTagRegex.
_TAG_RE = re.compile(
    "<(?P<slash>/)?(?P<name>(?:[A-Za-z0-9_]+:)?[A-Za-z_][A-Za-z0-9_]*)"
    "(?P<rest>(?:\"[^\"]*\"|'[^']*'|[^\"'/>])*)(?P<self>/)?>"
)
# Форматы ниже реестра профиля. Та же таблица, что $belowProfile в
# Get-ConfigDumpCompatibilityModeForFormatVersion (ConfigDump.Defaults.ps1).
_PLATFORM_MINOR_BELOW_PROFILE = {
    "2.4": 10,
    "2.5": 11,
    "2.6": 12,
    "2.7": 13,
    "2.8": 14,
    "2.9": 15,
    "2.9.1": 16,
    "2.10": 17,
    "2.11": 18,
    "2.12": 19,
}
_XML_ATTR_VERSION_RE = re.compile(
    r'(?<!<\?xml )(\bversion=")([0-9]+(?:\.[0-9]+){1,2})(")'
)
_META_VERSION_RE = re.compile(
    r'<(?:MetaDataObject|ConfigDumpInfo|PredefinedData)\b[^>]*\bversion="([0-9]+(?:\.[0-9]+){1,2})"'
)
_ANY_NON_XML_DECL_VERSION_RE = re.compile(
    r'(?<!<\?xml )version="([0-9]+(?:\.[0-9]+){1,2})"'
)


@lru_cache(maxsize=8)
def _read_format_profile(path_str: str) -> dict:
    profile_path = Path(path_str)
    if not profile_path.is_file():
        raise FileNotFoundError(
            f"format-profile.json not found: {profile_path} "
            "(run scripts/tools/extract-format-profile.py)"
        )
    data = json.loads(profile_path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError(f"format-profile.json is not an object: {profile_path}")
    return data


def load_format_profile(path: Path | str | None = None) -> dict:
    """Профиль формата. path подменяет файл для теста; по умолчанию FORMAT_PROFILE_PATH.

    Нет файла — FileNotFoundError. Кэш ключуется путём, cache_clear сбрасывает и план convert.
    """
    profile_path = FORMAT_PROFILE_PATH if path is None else Path(path)
    return _read_format_profile(str(profile_path))


def _clear_format_profile_cache() -> None:
    _read_format_profile.cache_clear()
    plan_fn = globals().get("_conversion_plan")
    cache_clear = getattr(plan_fn, "cache_clear", None)
    if cache_clear is not None:
        cache_clear()


load_format_profile.cache_clear = _clear_format_profile_cache  # type: ignore[attr-defined]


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
# Снимок после успешной загрузки. format_allows_* его не читает: пустой словарь
# при отсутствующем JSON не должен выглядеть как «ограничений нет».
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
    # Импорт возможен до первого extract. Гейты ниже падают, а не читают пустые карты.
    pass


def format_version_supported(dump_format_version: str) -> bool:
    return format_version_at_least(
        dump_format_version, SUPPORTED_DUMP_FORMAT_MIN
    ) and format_version_at_least(SUPPORTED_DUMP_FORMAT_MAX, dump_format_version)


def _version_map(key: str) -> dict:
    """Карта гейтов из профиля. Нет файла, нет объекта или пустая карта — ошибка.

    Имя, которого нет в непустой карте, по-прежнему не гейт (как в PowerShell).
    Пустая карта не означает «разрешено всё»: иначе отсутствующий JSON неотличим от профиля без ограничений.
    """
    raw = _profile().get(key)
    if not isinstance(raw, dict) or not raw:
        raise ValueError(
            f"format-profile.json {key} is missing or empty; "
            "refusing to treat every name as allowed "
            "(run scripts/tools/extract-format-profile.py)"
        )
    return raw


def _allows_named_version(dump_format_version: str, name: str, key: str) -> bool:
    raw = _version_map(key)
    if name not in raw:
        return True
    minimum = raw[name]
    if not isinstance(minimum, str) or not minimum.strip():
        raise ValueError(
            f"format-profile.json {key}[{name!r}] has no version "
            "(run scripts/tools/extract-format-profile.py)"
        )
    return format_version_at_least(dump_format_version, minimum.strip())


def format_allows_property(dump_format_version: str, property_name: str) -> bool:
    return _allows_named_version(dump_format_version, property_name, "propertyMinVersion")


def format_allows_mobile_functionality(
    dump_format_version: str, functionality_name: str
) -> bool:
    return _allows_named_version(
        dump_format_version, functionality_name, "mobileFunctionalityMinVersion"
    )


def _compatibility_mode_from_platform_map(fmt: str, profile: dict) -> str:
    """Как Get-ConfigDumpCompatibilityModeForFormatVersion.

    Карта профиля, затем 2.21+, затем таблица форматов ниже реестра, затем max.
    """
    minors = profile.get("platformMinorByFormat") or {}
    if fmt in minors:
        return f"Version8_3_{int(minors[fmt])}"
    if format_version_at_least(fmt, "2.21"):
        return "Version8_5_1"
    below = _PLATFORM_MINOR_BELOW_PROFILE.get(fmt)
    if below is not None:
        return f"Version8_3_{below}"
    max_fmt = str((profile.get("supportedRange") or {}).get("max") or "")
    if max_fmt in minors:
        return f"Version8_3_{int(minors[max_fmt])}"
    raise KeyError(
        "format-profile.json platformMinorByFormat has no entry for "
        f"{fmt!r} or supportedRange.max"
    )


def compatibility_modes_for_format(dump_format_version: str) -> tuple[str, str]:
    """Пара (CompatibilityMode, ConfigurationExtensionCompatibilityMode), как в PS-профиле."""
    fmt = dump_format_version.strip()
    p = _profile()
    defaults = (p.get("defaultsByFormat") or {}).get(fmt) or {}
    compat = str(defaults.get("CompatibilityMode") or "")
    ext = str(defaults.get("ConfigurationExtensionCompatibilityMode") or "")
    if not compat:
        compat = _compatibility_mode_from_platform_map(fmt, p)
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


def _is_xml_name_continue(ch: str) -> bool:
    code = ord(ch)
    if code >= 128:
        return False
    return ch.isalnum() or ch == "_"


def _open_tag_present(xml_text: str, local: str) -> bool:
    """Есть открывающий тег с этим local-name (`<Name` или `:Name`), не префикс более длинного имени."""
    if not local or local not in xml_text:
        return False
    n = len(xml_text)
    for prefix in ("<", ":"):
        needle = prefix + local
        start = 0
        ln = len(needle)
        while True:
            i = xml_text.find(needle, start)
            if i < 0:
                break
            end = i + ln
            if end >= n or not _is_xml_name_continue(xml_text[end]):
                return True
            start = i + 1
    return False


def _markup_skip_end(text: str, lt: int) -> int | None:
    if text.startswith("<!--", lt):
        end = text.find("-->", lt + 4)
        return len(text) if end < 0 else end + 3
    if text.startswith("<![CDATA[", lt):
        end = text.find("]]>", lt + 9)
        return len(text) if end < 0 else end + 3
    if text.startswith("<?", lt):
        end = text.find("?>", lt + 2)
        return len(text) if end < 0 else end + 2
    if text.startswith("<!", lt):
        end = text.find(">", lt + 2)
        return len(text) if end < 0 else end + 1
    return None


def _expand_element_start(text: str, start: int) -> int:
    """Захватить предшествующие \\r?\\n?[ \\t]* — как прежний поэлементный regex."""
    i = start
    while i > 0 and text[i - 1] in " \t":
        i -= 1
    if i > 0 and text[i - 1] == "\n":
        i -= 1
        if i > 0 and text[i - 1] == "\r":
            i -= 1
    elif i > 0 and text[i - 1] == "\r":
        i -= 1
    return i


def _apply_spans(text: str, spans: list[tuple[int, int]]) -> str:
    if not spans:
        return text
    merged: list[list[int]] = []
    for start, end in sorted(spans):
        if end < start:
            continue
        if start < 0:
            start = 0
        if merged and start <= merged[-1][1]:
            if end > merged[-1][1]:
                merged[-1][1] = end
        else:
            merged.append([start, end])
    parts: list[str] = []
    cursor = 0
    for start, end in merged:
        if start > cursor:
            parts.append(text[cursor:start])
        if end > cursor:
            cursor = end
    parts.append(text[cursor:])
    new = "".join(parts)
    return text if new == text else new


def _ambiguous_strip_names(profile: dict | None = None) -> frozenset[str]:
    """Имена, которые нельзя снимать без ownerLocalName. Список только из профиля."""
    raw = (profile if profile is not None else _profile()).get("ambiguousPropertyNames")
    if not isinstance(raw, list):
        raise ValueError(
            "format-profile.json ambiguousPropertyNames is missing "
            "(run scripts/tools/extract-format-profile.py)"
        )
    names: list[str] = []
    for item in raw:
        if not isinstance(item, str) or not item:
            raise ValueError(
                "format-profile.json ambiguousPropertyNames entries must be non-empty strings "
                "(run scripts/tools/extract-format-profile.py)"
            )
        names.append(item)
    return frozenset(names)


def _rule_matches(
    local: str,
    stack: list,
    by_name: dict,
) -> bool:
    opts = by_name.get(local)
    if not opts or not stack:
        return False
    parent = stack[-1][0]
    ancestors: set[str] | None = None
    for parent_name, owner in opts:
        if not parent_name or parent_name != parent:
            continue
        if not owner:
            return True
        if ancestors is None:
            ancestors = {frame[0] for frame in stack}
        if owner in ancestors:
            return True
    return False


def _names_hit(xml_text: str, by_name: dict) -> bool:
    return any(name and name in xml_text for name in by_name)


def _remove_scoped_elements(
    xml_text: str,
    prop_by_name: dict[str, tuple[tuple[str, str], ...]],
    mobile_by_name: dict[str, tuple[tuple[str, str], ...]],
) -> str:
    """Снять свойства и mobile-блоки одним обходом стека тегов.

    Комментарии, CDATA и инструкции разбора пропускаются. Свойство снимается,
    если родитель и владелец совпали с правилом. Mobile-имя — текст вложенного
    элемента с тем же local-name, что родитель; снимается весь родительский элемент,
    и только если владелец из правила есть среди предков.
    """
    if not xml_text:
        return xml_text
    prop_hit = bool(prop_by_name) and _names_hit(xml_text, prop_by_name)
    mobile_hit = bool(mobile_by_name) and _names_hit(xml_text, mobile_by_name)
    if not prop_hit and not mobile_hit:
        return xml_text

    # local, start, remove, open_end
    stack: list[tuple[str, int, bool, int]] = []
    spans: list[tuple[int, int]] = []
    i = 0
    n = len(xml_text)
    while i < n:
        lt = xml_text.find("<", i)
        if lt < 0:
            break
        skipped = _markup_skip_end(xml_text, lt)
        if skipped is not None:
            i = skipped
            continue
        match = _TAG_RE.match(xml_text, lt)
        if match is None:
            i = lt + 1
            continue
        raw = match.group("name")
        colon = raw.rfind(":")
        local = raw[colon + 1 :] if colon >= 0 else raw
        is_close = bool(match.group("slash"))
        is_self = bool(match.group("self"))
        if is_close:
            if stack and stack[-1][0] == local:
                _open_local, start, remove, open_end = stack.pop()
                if mobile_hit and stack and local == stack[-1][0]:
                    inner = xml_text[open_end : match.start()]
                    if "<" not in inner:
                        key = inner.strip()
                        if key and _rule_matches(key, stack, mobile_by_name):
                            parent_local, parent_start, _parent_remove, parent_open_end = stack[-1]
                            stack[-1] = (parent_local, parent_start, True, parent_open_end)
                if remove:
                    spans.append((_expand_element_start(xml_text, start), match.end()))
            i = match.end()
            continue
        remove = bool(prop_hit) and _rule_matches(local, stack, prop_by_name)
        if is_self:
            if remove:
                spans.append((_expand_element_start(xml_text, match.start()), match.end()))
        else:
            stack.append((local, match.start(), remove, match.end()))
        i = match.end()
    return _apply_spans(xml_text, spans)


def _require_rule_list(key: str) -> list:
    rules = _profile().get(key)
    if not isinstance(rules, list):
        raise ValueError(
            f"format-profile.json has no {key} array "
            "(run scripts/tools/extract-format-profile.py)"
        )
    return rules


def _group_scope_rules(
    rows: list[tuple[str, str, str]],
) -> dict[str, tuple[tuple[str, str], ...]]:
    grouped: dict[str, list[tuple[str, str]]] = {}
    for name, parent, owner in rows:
        grouped.setdefault(name, []).append((parent, owner))
    return {name: tuple(opts) for name, opts in grouped.items()}


def _scoped_rules_might_apply(xml_text: str, by_name: dict) -> bool:
    """Грубая проверка по всем правилам сразу: имя, родитель и владелец как теги.

    Ложных пропусков нет: совпадение подстроки имени или тега вне scope
    лишь откладывает ранний выход, точное снятие делает обход стека.
    """
    for name, opts in by_name.items():
        if not name or name not in xml_text:
            continue
        for parent, owner in opts:
            if not parent or not _open_tag_present(xml_text, parent):
                continue
            if owner and not _open_tag_present(xml_text, owner):
                continue
            return True
    return False


def _scope_rows(key: str, ver: str, ambiguous: frozenset[str]) -> list[tuple[str, str, str]]:
    rows: list[tuple[str, str, str]] = []
    for raw in _require_rule_list(key):
        if not isinstance(raw, dict):
            continue
        name = str(raw.get("name") or "")
        minimum = str(raw.get("minVersion") or "")
        parent = str(raw.get("parentLocalName") or "")
        owner = str(raw.get("ownerLocalName") or "")
        if not name or not minimum or not parent:
            continue
        if name in ambiguous and not owner:
            continue
        if format_version_at_least(ver, minimum):
            continue
        rows.append((name, parent, owner))
    return rows


@lru_cache(maxsize=32)
def _conversion_plan(ver: str) -> dict:
    """Один план на версию: словари strip по имени, оба CompatibilityMode.

    Словарь правил собирается здесь, а не заново на каждый файл.
    """
    profile = _profile()
    ambiguous = _ambiguous_strip_names(profile)
    prop_by_name = _group_scope_rules(_scope_rows("propertyStripRules", ver, ambiguous))
    mobile_by_name = _group_scope_rules(_scope_rows("mobileStripRules", ver, ambiguous))
    compat, ext = compatibility_modes_for_format(ver)
    return {
        "ver": ver,
        "prop_by_name": prop_by_name,
        "mobile_by_name": mobile_by_name,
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
    if _scoped_rules_might_apply(xml_text, plan["prop_by_name"]):
        return False
    if _scoped_rules_might_apply(xml_text, plan["mobile_by_name"]):
        return False
    if _compat_needs_lowering(xml_text, plan):
        return False
    return True


# Контракт convert/repair один с Convert-ConfigDumpXmlToFormatVersion.
# Расхождение PS↔Python ловит scripts/tools/ci_format_profile_smoke.py.
def convert_xml_to_format_version(xml_text: str, dump_format_version: str) -> str:
    """Привести XML к профилю формата (штамп, свойства, mobile, CompatibilityMode).

    Уже целевой текст возвращается тем же объектом, без обхода тегов.
    Свойства и mobile снимаются только в scope правила (родитель и владелец).
    """
    plan = _conversion_plan(dump_format_version.strip())
    if _xml_already_at_format_plan(xml_text, plan):
        return xml_text
    text = _remove_scoped_elements(xml_text, plan["prop_by_name"], plan["mobile_by_name"])
    if "<ConfigurationExtensionCompatibilityMode>" in text:
        text = _cap_compat_element(text, plan["ext_re"], plan["ext_mode"], plan["ext_rank"])
    if "<CompatibilityMode>" in text:
        text = _cap_compat_element(text, plan["compat_re"], plan["compat_mode"], plan["compat_rank"])
    if 'version="' in text:
        text = _XML_ATTR_VERSION_RE.sub(rf"\g<1>{plan['ver']}\g<3>", text)
    return text
