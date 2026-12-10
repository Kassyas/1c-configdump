# -*- coding: utf-8 -*-
"""Пути пакета и профили формата XML-выгрузки 2.13–2.20."""
from __future__ import annotations

import re
from pathlib import Path

PACKAGE_DIR = Path(__file__).resolve().parent
# configdump -> python -> lib -> scripts
SCRIPTS_DIR = PACKAGE_DIR.parents[2]
LIB_DIR = PACKAGE_DIR.parents[1]
PYTHON_LIB_DIR = PACKAGE_DIR.parent

# Имена корней выгрузки по умолчанию (переопределяются CLI/настройками).
DEFAULT_MAIN_CONFIG_ROOT = "Конфигурация"
DEFAULT_EXTENSION_ROOT = "Расширение"

# Версия формата XML по умолчанию (MetaDataObject/@version). См. профили 2.13–2.20.
DEFAULT_DUMP_FORMAT_VERSION = "2.20"
SUPPORTED_DUMP_FORMAT_MIN = "2.13"
SUPPORTED_DUMP_FORMAT_MAX = "2.20"

# Свойство → минимальная версия формата (эталон samples-1c-platform / XSD).
FORMAT_PROPERTY_MIN_VERSION = {
    "UseOneCommand": "2.14",
    "DefaultReportAppearanceTemplate": "2.15",
    "DatabaseTablespacesUseMode": "2.16",
    "BinaryDataStorageMode": "2.16",
    "AllowedIncomingShareRequestTypes": "2.17",
    "TypeReductionMode": "2.18",
    "BinaryDataBlockStorageUseMode": "2.19",
    "BinaryDataStorageLocationUse": "2.19",
    "AdditionalIndexes": "2.19",
    "LineNumberLength": "2.20",
    # 2.21 (8.5) — вырезать при цели ≤2.20
    "AuxiliaryReportForm": "2.21",
    "AuxiliaryReportVariantForm": "2.21",
    "AuxiliaryReportSettingsForm": "2.21",
    "AuxiliaryDynamicListSettingsForm": "2.21",
    "AuxiliaryDataHistoryChangeHistoryForm": "2.21",
    "AuxiliaryDataHistoryVersionDataForm": "2.21",
    "AuxiliaryDataHistoryVersionDifferencesForm": "2.21",
    "AuxiliaryCollaborationSystemUsersChoiceForm": "2.21",
    "MainClientApplicationWindowInterfaceVariant": "2.21",
    "ClientApplicationTheme": "2.21",
    "ClientApplicationWindowsOpenVariant": "2.21",
    "Caption": "2.21",
    "ShortCaption": "2.21",
    "Version85InterfaceMigrationMode": "2.21",
    # 2.22+
    "DynamicDataRestructuringUseMode": "2.22",
}

# UsedMobileApplicationFunctionalities → мин. версия формата.
FORMAT_MOBILE_FUNCTIONALITY_MIN_VERSION = {
    "Videoconferences": "2.15",
    "NFC": "2.16",
    "DocumentScanning": "2.16",
    "SpeechToText": "2.17",
    "Geofences": "2.17",
    "IncomingShareRequests": "2.17",
    "AllIncomingShareRequestsTypesProcessing": "2.17",
    "TextToSpeech": "2.18",
}

_MOBILE_BASE = (
    "Biometrics",
    "Location",
    "BackgroundLocation",
    "BluetoothPrinters",
    "WiFiPrinters",
    "Contacts",
    "Calendars",
    "PushNotifications",
    "LocalNotifications",
    "InAppPurchases",
    "PersonalComputerFileExchange",
    "Ads",
    "NumberDialing",
    "CallProcessing",
    "CallLog",
    "AutoSendSMS",
    "ReceiveSMS",
    "SMSLog",
    "Camera",
    "Microphone",
    "MusicLibrary",
    "PictureAndVideoLibraries",
    "AudioPlaybackAndVibration",
    "BackgroundAudioPlaybackAndVibration",
    "InstallPackages",
    "OSBackup",
    "ApplicationUsageStatistics",
    "BarcodeScanning",
    "BackgroundAudioRecording",
    "AllFilesAccess",
)

_PLATFORM_MINOR_BY_FORMAT = {
    "2.13": 20,
    "2.14": 21,
    "2.15": 22,
    "2.16": 23,
    "2.17": 24,
    "2.18": 25,
    "2.19": 26,
    "2.20": 27,
}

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


def _parse_format_version(ver: str) -> tuple[int, int, int]:
    parts = [int(x) for x in ver.split(".")]
    while len(parts) < 3:
        parts.append(0)
    return parts[0], parts[1], parts[2]


def format_version_at_least(current: str, minimum: str) -> bool:
    return _parse_format_version(current.strip()) >= _parse_format_version(minimum.strip())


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


def compatibility_mode_for_format(dump_format_version: str) -> str:
    fmt = dump_format_version.strip()
    if format_version_at_least(fmt, "2.21"):
        return "Version8_5_1"
    minor = _PLATFORM_MINOR_BY_FORMAT.get(fmt, 27)
    return f"Version8_3_{minor}"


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


def _update_compat_element_if_newer(text: str, element_name: str, target_mode: str) -> str:
    target_rank = _compatibility_mode_rank(target_mode)
    pattern = re.compile(
        rf"(?s)(<{re.escape(element_name)}>)([^<]*)(</{re.escape(element_name)}>)"
    )

    def _repl(m: re.Match[str]) -> str:
        cur = m.group(2).strip()
        cur_rank = _compatibility_mode_rank(cur)
        if cur_rank > target_rank >= 0:
            return f"{m.group(1)}{target_mode}{m.group(3)}"
        return m.group(0)

    return pattern.sub(_repl, text)


def convert_xml_to_format_version(xml_text: str, dump_format_version: str) -> str:
    """Привести XML к профилю формата (штамп, свойства, mobile, CompatibilityMode)."""
    ver = dump_format_version.strip()
    text = xml_text
    for prop, minimum in FORMAT_PROPERTY_MIN_VERSION.items():
        if format_version_at_least(ver, minimum):
            continue
        text = re.sub(_ELEMENT_RE_TMPL.format(name=re.escape(prop)), "", text)
    for name, minimum in FORMAT_MOBILE_FUNCTIONALITY_MIN_VERSION.items():
        if format_version_at_least(ver, minimum):
            continue
        text = re.sub(_MOBILE_BLOCK_RE_TMPL.format(name=re.escape(name)), "", text)
        text = re.sub(_ELEMENT_RE_TMPL.format(name=re.escape(name)), "", text)
    compat = compatibility_mode_for_format(ver)
    text = _update_compat_element_if_newer(
        text, "ConfigurationExtensionCompatibilityMode", compat
    )
    text = _update_compat_element_if_newer(text, "CompatibilityMode", compat)
    text = _XML_ATTR_VERSION_RE.sub(rf"\g<1>{ver}\g<3>", text)
    return text
