#!/usr/bin/env python3
import argparse
import html
import re
import shutil
import sys
import uuid
from pathlib import Path
from xml.etree import ElementTree as ET

from .layout import (
    DEFAULT_DUMP_FORMAT_VERSION,
    convert_xml_to_format_version,
    detect_dump_format_version,
    format_version_from_xml_head,
    standard_attribute_type_reduction_line,
)


# Элементы стиля платформы (style:…) — не требуют StyleItem в метаданных конфигурации.
PLATFORM_BUILTIN_STYLE_ITEMS = frozenset(
    {
        "SpecialTextColor",
        "SpecialBackColor",
        "SpecialBorderColor",
        "SpecialBackgroundColor",
        "BorderColor",
        "FormBackColor",
        "ButtonBackColor",
        "FormTextColor",
        "NegativeTextColor",
        "PositiveTextColor",
        "TextColor",
        "HyperlinkColor",
        "ToolTipBackColor",
        "ToolTipTextColor",
        "FieldSelectionBackColor",
        "FieldBackColor",
        "FieldTextColor",
    }
)

CFG_PREFIX_TO_TAG = {
    "DocumentRef": "Document",
    "CatalogRef": "Catalog",
    "EnumRef": "Enum",
    "ChartOfCharacteristicTypesRef": "ChartOfCharacteristicTypes",
    "ChartOfAccountsRef": "ChartOfAccounts",
    "ChartOfCalculationTypesRef": "ChartOfCalculationTypes",
    "ExchangePlanRef": "ExchangePlan",
    "BusinessProcessRef": "BusinessProcess",
    "TaskRef": "Task",
    "Characteristic": "ChartOfCharacteristicTypes",
    "DocumentJournalRef": "DocumentJournal",
    "DataProcessorObject": "DataProcessor",
    "ReportObject": "Report",
    "CatalogObject": "Catalog",
    "DocumentObject": "Document",
}

# Корневые типы для ссылок вида Type.Имя[.хвост] в MDObjectRef (как в ChildObjects)
_MD_OBJECT_ROOT_TAGS = frozenset(
    {
        "AccountingRegister",
        "AccumulationRegister",
        "BusinessProcess",
        "CalculationRegister",
        "Catalog",
        "ChartOfAccounts",
        "ChartOfCalculationTypes",
        "ChartOfCharacteristicTypes",
        "CommandGroup",
        "CommonAttribute",
        "CommonCommand",
        "CommonForm",
        "CommonModule",
        "CommonPicture",
        "CommonTemplate",
        "Constant",
        "DataProcessor",
        "DefinedType",
        "DocumentJournal",
        "DocumentNumerator",
        "Document",
        "Enum",
        "EventSubscription",
        "ExchangePlan",
        "FilterCriterion",
        "FunctionalOption",
        "FunctionalOptionsParameter",
        "HTTPService",
        "InformationRegister",
        "IntegrationService",
        "Language",
        "Report",
        "Role",
        "ScheduledJob",
        "Sequence",
        "SessionParameter",
        "SettingsStorage",
        "Bot",
        "ExternalDataSource",
        "Style",
        "StyleItem",
        "Subsystem",
        "Task",
        "WebService",
        "WebSocketClient",
        "WSReference",
        "XDTOPackage",
    }
)


def _pair_from_md_object_ref(val: str) -> tuple[str, str] | None:
    """Первый сегмент типа и имя объекта (до следующей точки), как в Split-LeadingMdTypeAndName."""
    q = val.strip()
    if "." not in q:
        return None
    tag, tail = q.split(".", 1)
    if tag not in _MD_OBJECT_ROOT_TAGS or not tail:
        return None
    idx = tail.find(".")
    name = tail[:idx] if idx >= 0 else tail
    name = name.strip()
    if not name:
        return None
    return tag, name


QUERY_PREFIX_TO_TAG = {
    "Документ": "Document",
    "Document": "Document",
    "Справочник": "Catalog",
    "Catalog": "Catalog",
    "Перечисление": "Enum",
    "Enum": "Enum",
    "ПланВидовХарактеристик": "ChartOfCharacteristicTypes",
    "ChartOfCharacteristicTypes": "ChartOfCharacteristicTypes",
    "ПланСчетов": "ChartOfAccounts",
    "ChartOfAccounts": "ChartOfAccounts",
    "ПланВидовРасчета": "ChartOfCalculationTypes",
    "ChartOfCalculationTypes": "ChartOfCalculationTypes",
    "ПланОбмена": "ExchangePlan",
    "ExchangePlan": "ExchangePlan",
    "БизнесПроцесс": "BusinessProcess",
    "BusinessProcess": "BusinessProcess",
    "Задача": "Task",
    "Task": "Task",
    "ЖурналДокументов": "DocumentJournal",
    "DocumentJournal": "DocumentJournal",
    "РегистрСведений": "InformationRegister",
    "InformationRegister": "InformationRegister",
    "РегистрНакопления": "AccumulationRegister",
    "AccumulationRegister": "AccumulationRegister",
    "РегистрБухгалтерии": "AccountingRegister",
    "AccountingRegister": "AccountingRegister",
    "РегистрРасчета": "CalculationRegister",
    "CalculationRegister": "CalculationRegister",
}


def ns_local(tag: str) -> str:
    return tag.split("}", 1)[1] if "}" in tag else tag


def get_child_keys(dump_root: Path) -> set[str]:
    cfg = dump_root / "Configuration.xml"
    if not cfg.exists():
        return set()
    try:
        tree = ET.parse(cfg)
    except ET.ParseError:
        return set()
    root = tree.getroot()
    if ns_local(root.tag) != "MetaDataObject":
        return set()
    conf = next((n for n in list(root) if ns_local(n.tag) == "Configuration"), None)
    if conf is None:
        return set()
    child_objects = next((n for n in list(conf) if ns_local(n.tag) == "ChildObjects"), None)
    if child_objects is None:
        return set()
    out = set()
    for n in list(child_objects):
        name = (n.text or "").strip()
        if name:
            out.add(f"{ns_local(n.tag)}.{name}")
    return out


def collect_missing_dependencies(dump_root: Path, child_keys: set[str]) -> list[str]:
    missing = set()
    # cfg: — стандартный префикс; dNNpNN: — namespace-префикс current-config,
    # которым платформа пишет типы в части выгрузок (префикс вида dNNpNN:).
    rx_cfg = re.compile(r"(?:cfg|d\d+p\d+):(\w+)\.(\w+)")
    rx_ref = re.compile(r"<xr:Ref>\s*([^<]+?)\s*</xr:Ref>")
    q_prefixes = "|".join(re.escape(k) for k in QUERY_PREFIX_TO_TAG.keys())
    rx_query = re.compile(rf"(?<![\w])({q_prefixes})\.([\wА-Яа-я]+)") if q_prefixes else None

    for xml_file in dump_root.rglob("*.xml"):
        if xml_file.name == "Configuration.xml" and xml_file.parent == dump_root:
            continue
        text = xml_file.read_text(encoding="utf-8", errors="ignore")

        for m in rx_cfg.finditer(text):
            prefix, obj_name = m.group(1), m.group(2)
            tag = CFG_PREFIX_TO_TAG.get(prefix)
            if not tag:
                continue
            key = f"{tag}.{obj_name}"
            if key not in child_keys:
                missing.add(f"{xml_file} -> {key} (cfg)")

        for m in rx_ref.finditer(text):
            v = m.group(1).strip()
            if "." not in v:
                continue
            tag, obj_name = v.split(".", 1)
            if tag == "StdPicture" or not obj_name:
                continue
            key = f"{tag}.{obj_name}"
            if key not in child_keys:
                missing.add(f"{xml_file} -> {key} (xr:Ref)")

        for pat in (
            r'xsi:type="xr:MDObjectRef">\s*([^<]+?)\s*<',
            r'<xr:Item[^>]*xsi:type="xr:MDObjectRef"[^>]*>\s*([^<]+?)\s*</xr:Item>',
        ):
            for m in re.finditer(pat, text):
                pair = _pair_from_md_object_ref(m.group(1))
                if not pair:
                    continue
                tag, obj_name = pair
                key = f"{tag}.{obj_name}"
                if key not in child_keys:
                    missing.add(f"{xml_file} -> {key} (MDObjectRef)")

        if rx_query:
            for m in rx_query.finditer(text):
                qp, obj_name = m.group(1), m.group(2)
                tag = QUERY_PREFIX_TO_TAG.get(qp)
                if not tag:
                    continue
                key = f"{tag}.{obj_name}"
                if key not in child_keys:
                    missing.add(f"{xml_file} -> {key} (QueryText)")

        # Цветовые ссылки style:Имя → StyleItem (не любой style:, чтобы не требовать заглушки для шрифтов)
        _style_color_el = r"<(?:BackColor|TextColor|TitleTextColor|BorderColor|LineColor|HyperlinkColor)>style:([^<]+)</"
        for m in re.finditer(_style_color_el, text):
            si_name = (m.group(1) or "").strip()
            if not si_name:
                continue
            if si_name in PLATFORM_BUILTIN_STYLE_ITEMS:
                continue
            key = f"StyleItem.{si_name}"
            if key not in child_keys:
                missing.add(f"{xml_file} -> {key} (style:color)")
        for m in re.finditer(r'xsi:type="v8ui:Color">style:([^<]+)<', text):
            si_name = (m.group(1) or "").strip()
            if not si_name:
                continue
            if si_name in PLATFORM_BUILTIN_STYLE_ITEMS:
                continue
            key = f"StyleItem.{si_name}"
            if key not in child_keys:
                missing.add(f"{xml_file} -> {key} (style:color)")

        # Зависимости форм: <Item>FunctionalOption.Имя</Item>
        for m in re.finditer(r"<Item>\s*FunctionalOption\.([^<]+?)\s*</Item>", text):
            obj_name = (m.group(1) or "").strip()
            if not obj_name or "." in obj_name:
                continue
            key = f"FunctionalOption.{obj_name}"
            if key not in child_keys:
                missing.add(f"{xml_file} -> {key} (form Item)")

        # Команда «По значению» у регистра — в фрагменте чаще всего не хватает самого регистра
        for m in re.finditer(
            r"<Command>\s*(InformationRegister|AccumulationRegister|AccountingRegister|CalculationRegister)"
            r"\.([^.]+)\.StandardCommand\.OpenByValue\.([^.]+)\s*</Command>",
            text,
        ):
            reg_tag, reg_name = m.group(1), m.group(2).strip()
            if not reg_name:
                continue
            rk = f"{reg_tag}.{reg_name}"
            if rk not in child_keys:
                missing.add(f"{xml_file} -> {rk} (OpenByValue)")

        # Кнопки / командная панель: CommonCommand.*, Document.*.StandardCommand.*, CommonPicture.* и т.д.
        # Не КД: Form.Command.*, Form.StandardCommand.*, Form.Item.* (см. Expand-MetadataReferencesInText в Normalize).
        for m in re.finditer(r"<CommandName>\s*([^<]+?)\s*</CommandName>", text):
            v = (m.group(1) or "").strip()
            if not v or v == "0":
                continue
            if v.startswith("Form.Command."):
                continue
            if v.startswith("Form.StandardCommand."):
                continue
            if v.startswith("Form.Item."):
                continue
            if re.match(r"^\d+(:[0-9a-fA-F-]+)?$", v):
                continue
            pair = _pair_from_md_object_ref(v)
            if not pair:
                continue
            tag, obj_name = pair
            key = f"{tag}.{obj_name}"
            if key not in child_keys:
                missing.add(f"{xml_file} -> {key} (CommandName)")

    return sorted(missing)


def missing_metadata_pairs(
    dump_root: Path,
    merge_child_keys_from: Path | None = None,
) -> set[tuple[str, str]]:
    """Пары (тип метаданных, имя) без дубликата в Configuration.xml — для подтягивания из git.

    merge_child_keys_from: для расширения — корень основной выгрузки (рядом с папкой расширения);
    объекты, объявленные там, считаются доступными при загрузке расширения поверх основной КФ.
    """
    ck = get_child_keys(dump_root)
    if merge_child_keys_from is not None and merge_child_keys_from.is_dir():
        ck = ck | get_child_keys(merge_child_keys_from)
    out: set[tuple[str, str]] = set()
    for line in collect_missing_dependencies(dump_root, ck):
        if " -> " not in line:
            continue
        rest = line.split(" -> ", 1)[1]
        if " (" not in rest:
            continue
        key = rest.rsplit(" (", 1)[0].strip()
        if "." not in key:
            continue
        tag, name = key.split(".", 1)
        out.add((tag, name))
    return out


def child_objects_warnings(dump_root: Path) -> list[str]:
    warnings = []
    for folder in ("DataProcessors", "Reports", "Catalogs", "Documents"):
        base = dump_root / folder
        if not base.exists():
            continue
        for obj_xml in base.glob("*.xml"):
            obj_name = obj_xml.stem
            forms_dir = base / obj_name / "Forms"
            if not forms_dir.exists():
                continue
            forms_in_files = {p.stem for p in forms_dir.glob("*.xml")}
            forms_in_files.update(
                p.name
                for p in forms_dir.iterdir()
                if p.is_dir() and (p / "Ext" / "Form.xml").is_file()
            )
            forms_in_child = set()
            try:
                tree = ET.parse(obj_xml)
            except ET.ParseError:
                warnings.append(f"Не удалось прочитать XML: {obj_xml}")
                continue
            root = tree.getroot()
            type_node = next((n for n in list(root) if isinstance(n.tag, str)), None)
            if type_node is None:
                continue
            child_objects = next((n for n in list(type_node) if ns_local(n.tag) == "ChildObjects"), None)
            if child_objects is None:
                child_objects = []
            for co in child_objects:
                if ns_local(co.tag) == "Form":
                    nm = (co.text or "").strip()
                    if nm:
                        forms_in_child.add(nm)

            for nm in sorted(forms_in_files - forms_in_child):
                warnings.append(f"Файл формы есть, но не указан в ChildObjects: {folder}.{obj_name} -> Form.{nm}")
            for nm in sorted(forms_in_child - forms_in_files):
                warnings.append(f"Форма указана в ChildObjects, но файл отсутствует: {folder}.{obj_name} -> Form.{nm}")
    return warnings


_RX_SIMPLE_FORM_OR_TEMPLATE_CHILD = re.compile(
    r"[ \t]*<(Form|Template)>([^<]+)</\1>[ \t]*\r?\n?"
)
_RX_MD_IDENTIFIER = re.compile(r"^[A-Za-zА-Яа-яЁё_][A-Za-zА-Яа-яЁё0-9_]*$")
_DEFAULT_FORM_PROPERTY_TAGS = (
    "DefaultObjectForm",
    "DefaultListForm",
    "DefaultChoiceForm",
    "DefaultFolderForm",
    "DefaultRecordForm",
    "AuxiliaryObjectForm",
    "AuxiliaryListForm",
    "AuxiliaryChoiceForm",
    "AuxiliaryFolderForm",
    "AuxiliaryRecordForm",
)
_DEFAULT_TEMPLATE_PROPERTY_TAGS = ("DefaultTemplate",)


def _write_dump_xml_preserving_bom(xml_path: Path, text: str, raw0: bytes) -> None:
    data = text.encode("utf-8")
    if raw0.startswith(b"\xef\xbb\xbf"):
        data = b"\xef\xbb\xbf" + data
    xml_path.write_bytes(data)


def _child_bundle_file_exists(obj_dir: Path, kind: str, name: str) -> bool:
    sub = "Forms" if kind == "Form" else "Templates"
    # Формат 2.20: форма и макет лежат как <Sub>/<Имя>/Ext/Form.xml (Template.xml).
    # <Sub>/<Имя>.xml есть в других форматах; достаточно любого из двух файлов.
    if (obj_dir / sub / f"{name}.xml").is_file():
        return True
    ext_file = "Form.xml" if kind == "Form" else "Template.xml"
    return (obj_dir / sub / name / "Ext" / ext_file).is_file()


def strip_missing_form_and_template_child_objects(dump_root: Path) -> list[str]:
    """
    Удаляет <Form>/<Template> из ChildObjects и очищает Default*Form / DefaultTemplate,
    если нет ни Forms/<Имя>.xml, ни Forms/<Имя>/Ext/Form.xml (для макета — Template.xml).
    Иначе конфигуратор падает с «Файл объекта не существует».
    """
    dump_root = dump_root.resolve()
    stripped: list[str] = []
    folders = sorted(set(MD_TAG_TO_FOLDER.values()))
    for folder in folders:
        base = dump_root / folder
        if not base.is_dir():
            continue
        for obj_xml in base.glob("*.xml"):
            obj_dir = base / obj_xml.stem
            try:
                raw0 = obj_xml.read_bytes()
                text = raw0.decode("utf-8-sig")
            except (OSError, UnicodeDecodeError):
                continue
            if "<Form>" not in text and "<Template>" not in text:
                if not any(f"<{tag}>" in text for tag in _DEFAULT_FORM_PROPERTY_TAGS):
                    continue

            removed: list[str] = []

            def _repl_child(match: re.Match[str]) -> str:
                kind = match.group(1)
                name = match.group(2).strip()
                # <Template>/path</Template> у HTTP-сервиса — шаблон URL, не макет объекта.
                if kind == "Template":
                    prefix = text[: match.start()]
                    if prefix.rfind("<URLTemplate") > prefix.rfind("<ChildObjects"):
                        return match.group(0)
                    if not _RX_MD_IDENTIFIER.match(name):
                        return match.group(0)
                if not name or _child_bundle_file_exists(obj_dir, kind, name):
                    return match.group(0)
                removed.append(f"{kind}.{name}")
                return ""

            new_text = _RX_SIMPLE_FORM_OR_TEMPLATE_CHILD.sub(_repl_child, text)

            for prop in _DEFAULT_FORM_PROPERTY_TAGS:
                pattern = rf"<{prop}>([^<]+)</{prop}>"

                def _repl_prop(match: re.Match[str], prop_name: str = prop) -> str:
                    value = match.group(1).strip()
                    if _metadata_form_file_exists(dump_root, value):
                        return match.group(0)
                    form_name = ""
                    if ".Form." in value:
                        form_name = value.rsplit(".Form.", 1)[-1].strip()
                    if form_name and _child_bundle_file_exists(obj_dir, "Form", form_name):
                        return match.group(0)
                    if form_name:
                        removed.append(f"{prop_name}.{form_name}")
                    else:
                        removed.append(prop_name)
                    return f"<{prop_name}/>"

                new_text = re.sub(pattern, _repl_prop, new_text)

            for prop in _DEFAULT_TEMPLATE_PROPERTY_TAGS:
                pattern = rf"<{prop}>([^<]+)</{prop}>"

                def _repl_tmpl(match: re.Match[str], prop_name: str = prop) -> str:
                    value = match.group(1).strip()
                    tmpl_name = ""
                    if ".Template." in value:
                        tmpl_name = value.rsplit(".Template.", 1)[-1].strip()
                    if tmpl_name and _child_bundle_file_exists(obj_dir, "Template", tmpl_name):
                        return match.group(0)
                    if tmpl_name:
                        removed.append(f"{prop_name}.{tmpl_name}")
                    else:
                        removed.append(prop_name)
                    return f"<{prop_name}/>"

                new_text = re.sub(pattern, _repl_tmpl, new_text)

            if new_text == text or not removed:
                continue
            _write_dump_xml_preserving_bom(obj_xml, new_text, raw0)
            stripped.append(f"{folder}/{obj_xml.name}: {', '.join(removed)}")
    return stripped


# Каталог выгрузки для типа метаданных (как в sync_configdump.py / Normalize-ConfigurationDump.ps1)
MD_TAG_TO_FOLDER: dict[str, str] = {
    "AccountingRegister": "AccountingRegisters",
    "AccumulationRegister": "AccumulationRegisters",
    "Bot": "Bots",
    "BusinessProcess": "BusinessProcesses",
    "CalculationRegister": "CalculationRegisters",
    "Catalog": "Catalogs",
    "ChartOfAccounts": "ChartsOfAccounts",
    "ChartOfCalculationTypes": "ChartsOfCalculationTypes",
    "ChartOfCharacteristicTypes": "ChartsOfCharacteristicTypes",
    "CommandGroup": "CommandGroups",
    "CommonAttribute": "CommonAttributes",
    "CommonCommand": "CommonCommands",
    "CommonForm": "CommonForms",
    "CommonModule": "CommonModules",
    "CommonPicture": "CommonPictures",
    "CommonTemplate": "CommonTemplates",
    "Constant": "Constants",
    "DataProcessor": "DataProcessors",
    "DefinedType": "DefinedTypes",
    "DocumentJournal": "DocumentJournals",
    "DocumentNumerator": "DocumentNumerators",
    "Document": "Documents",
    "Enum": "Enums",
    "EventSubscription": "EventSubscriptions",
    "ExchangePlan": "ExchangePlans",
    "ExternalDataSource": "ExternalDataSources",
    "FilterCriterion": "FilterCriteria",
    "FunctionalOption": "FunctionalOptions",
    "FunctionalOptionsParameter": "FunctionalOptionsParameters",
    "HTTPService": "HTTPServices",
    "InformationRegister": "InformationRegisters",
    "IntegrationService": "IntegrationServices",
    "Language": "Languages",
    "Report": "Reports",
    "Role": "Roles",
    "ScheduledJob": "ScheduledJobs",
    "Sequence": "Sequences",
    "SessionParameter": "SessionParameters",
    "SettingsStorage": "SettingsStorages",
    "Style": "Styles",
    "StyleItem": "StyleItems",
    "Subsystem": "Subsystems",
    "Task": "Tasks",
    "WebService": "WebServices",
    "WebSocketClient": "WebSocketClients",
    "WSReference": "WSReferences",
    "XDTOPackage": "XDTOPackages",
}

FOLDER_TO_MD_TAG: dict[str, str] = {folder: tag for tag, folder in MD_TAG_TO_FOLDER.items()}


def missing_declared_object_files(dump_root: Path) -> list[str]:
    """Файл описания формы или макета, который конфигуратор откроет, но его нет.

    По <Form>/<Template> платформа открывает Forms/<Имя>.xml или Templates/<Имя>.xml.
    Если каталог Forms/<Имя> (Templates/<Имя>) уже есть, а этого файла нет, заглушки его
    не создают и /LoadConfigFromFiles падает с «Файл объекта не существует».
    Нет ни файла, ни каталога — ссылку снимет strip-missing-child-files.
    Файл описания без Ext/Form.xml или Ext/Template.xml сам по себе нормален:
    макет бывает Template.txt, Template.bin, а у части форм каталога нет.
    """
    dump_root = dump_root.resolve()
    problems: list[str] = []
    for folder in sorted(set(MD_TAG_TO_FOLDER.values())):
        base = dump_root / folder
        if not base.is_dir():
            continue
        for obj_xml in sorted(base.glob("*.xml")):
            try:
                text = obj_xml.read_text(encoding="utf-8-sig")
            except (OSError, UnicodeDecodeError):
                problems.append(
                    f"Не удалось прочитать XML: {obj_xml.relative_to(dump_root).as_posix()}"
                )
                continue
            if "<Form>" not in text and "<Template>" not in text:
                continue
            obj_dir = base / obj_xml.stem
            rel_obj = obj_xml.relative_to(dump_root).as_posix()
            for match in _RX_SIMPLE_FORM_OR_TEMPLATE_CHILD.finditer(text):
                kind = match.group(1)
                name = match.group(2).strip()
                if kind == "Template":
                    prefix = text[: match.start()]
                    if prefix.rfind("<URLTemplate") > prefix.rfind("<ChildObjects"):
                        continue
                if not name or not _RX_MD_IDENTIFIER.match(name):
                    continue
                sub = "Forms" if kind == "Form" else "Templates"
                descriptor = obj_dir / sub / f"{name}.xml"
                bundle = obj_dir / sub / name
                if descriptor.is_file() or not bundle.is_dir():
                    continue
                ext_name = "Form.xml" if kind == "Form" else "Template.xml"
                layout = bundle / "Ext" / ext_name
                present = (
                    layout.relative_to(dump_root).as_posix()
                    if layout.is_file()
                    else bundle.relative_to(dump_root).as_posix()
                )
                problems.append(
                    "Файл объекта не существует: "
                    f"{descriptor.relative_to(dump_root).as_posix()} — "
                    f"в {rel_obj} указан <{kind}>{name}</{kind}>, "
                    f"каталог есть ({present}), файла описания нет"
                )
    return problems

_RX_METADATA_FORM_REF = re.compile(
    r"^("
    + "|".join(sorted(MD_TAG_TO_FOLDER, key=len, reverse=True))
    + r")\.([А-Яа-яЁёA-Za-z0-9_]+)\.Form\.([А-Яа-яЁёA-Za-z0-9_]+)$"
)
_RX_FORM_REF_ELEMENT = re.compile(
    r"<([A-Za-z][A-Za-z0-9:]*)>(("
    + "|".join(sorted(MD_TAG_TO_FOLDER, key=len, reverse=True))
    + r")\.[^<]+\.Form\.[^<]+)</\1>"
)


def _metadata_form_file_exists(dump_root: Path, value: str) -> bool:
    m = _RX_METADATA_FORM_REF.match(value.strip())
    if not m:
        return False
    folder = MD_TAG_TO_FOLDER.get(m.group(1))
    if not folder:
        return False
    obj_dir = dump_root / folder / m.group(2)
    return _child_bundle_file_exists(obj_dir, "Form", m.group(3))


def _strip_journal_columns(text: str) -> str:
    """Колонки журнала ссылаются на реквизиты зарегистрированных документов; в фрагменте их обычно нет."""
    new_text = re.sub(r"(?s)\s*<Column\b[^>]*>.*?</Column>", "", text)
    new_text = re.sub(r"[ \t]*<Column>[^<]+</Column>\s*\r?\n?", "", new_text)
    return new_text


_REGISTER_RECORD_FOLDERS = {
    "AccumulationRegister": "AccumulationRegisters",
    "InformationRegister": "InformationRegisters",
    "AccountingRegister": "AccountingRegisters",
    "CalculationRegister": "CalculationRegisters",
}


def _filter_document_register_records(text: str, dump_root: Path) -> str:
    def _keep_item(match: re.Match[str]) -> str:
        kind = match.group(1)
        name = match.group(2)
        folder = _REGISTER_RECORD_FOLDERS.get(kind)
        if not folder:
            return ""
        if (dump_root / folder / f"{name}.xml").is_file():
            return match.group(0)
        return ""

    new_text = re.sub(
        r"[ \t]*<xr:Item\s[^>]*>((?:Accumulation|Information|Accounting|Calculation)Register)\.([^<]+)</xr:Item>\s*\r?\n?",
        _keep_item,
        text,
    )
    if re.search(r"<RegisterRecords>\s*</RegisterRecords>", new_text):
        new_text = re.sub(
            r"<RegisterRecords>\s*</RegisterRecords>",
            "<RegisterRecords/>",
            new_text,
        )
    return new_text


def _first_command_group_ref(dump_root: Path, reference_root: Path | None) -> str:
    cg_dir = dump_root / "CommandGroups"
    if cg_dir.is_dir():
        for p in sorted(cg_dir.glob("*.xml")):
            return f"CommandGroup.{p.stem}"
    return "FormCommandBarImportant"


def _ensure_child_in_configuration_xml(dump_root: Path, md_tag: str, name: str) -> None:
    cfg = dump_root / "Configuration.xml"
    if not cfg.is_file():
        return
    try:
        raw0 = cfg.read_bytes()
        text = raw0.decode("utf-8-sig")
    except (OSError, UnicodeDecodeError):
        return
    needle = f"<{md_tag}>{name}</{md_tag}>"
    if needle in text:
        return
    marker = "</ChildObjects>"
    idx = text.rfind(marker)
    if idx < 0:
        return
    insert = f"\t\t\t{needle}\n\t\t"
    new_text = text[:idx] + insert + text[idx:]
    _write_dump_xml_preserving_bom(cfg, new_text, raw0)


_COMMAND_GROUP_FALLBACK = "FormCommandBarImportant"
_RX_COMMAND_ELEMENT = re.compile(r"(?s)<Command\b[^>]*>.*?</Command>")
_RX_CATALOG_CODE_LENGTH = re.compile(r"<CodeLength>(\d+)</CodeLength>")
_RX_CATALOG_DESCRIPTION_LENGTH = re.compile(r"<DescriptionLength>(\d+)</DescriptionLength>")
_RX_INPUT_BY_STRING_FIELD = re.compile(r"\s*<xr:Field>([^<]+)</xr:Field>")
_FOLDERS_WITH_INPUT_BY_STRING = (
    "Catalogs",
    "ChartsOfCharacteristicTypes",
    "ChartsOfAccounts",
    "ChartsOfCalculationTypes",
    "ExchangePlans",
    "BusinessProcesses",
    "Tasks",
)


def _rewrite_command_groups_in_text(text: str, group_ref: str) -> str:
    fallback = group_ref.strip() or _COMMAND_GROUP_FALLBACK
    if fallback.startswith("CommandGroup.") and fallback.endswith("FormCommandBarImportant"):
        fallback = _COMMAND_GROUP_FALLBACK

    def _command_repl(match: re.Match[str]) -> str:
        block = match.group(0)
        block = re.sub(r"<Group\s*/>", f"<Group>{fallback}</Group>", block)
        block = re.sub(r"<Group>\s*</Group>", f"<Group>{fallback}</Group>", block)
        block = re.sub(r"<Group>[^<]*</Group>", f"<Group>{fallback}</Group>", block)
        return block

    return _RX_COMMAND_ELEMENT.sub(_command_repl, text)


def _iter_command_host_xml(dump_root: Path):
    yield from dump_root.rglob("Commands/*.xml")
    for folder in MD_TAG_TO_FOLDER.values():
        base = dump_root / folder
        if base.is_dir():
            yield from base.glob("*.xml")


def _fill_empty_command_groups(dump_root: Path, group_ref: str) -> list[str]:
    done: list[str] = []
    fallback = group_ref.strip() or _COMMAND_GROUP_FALLBACK
    if fallback.startswith("CommandGroup.") and "FormCommandBarImportant" in fallback:
        fallback = _COMMAND_GROUP_FALLBACK
    for xml_path in _iter_command_host_xml(dump_root):
        try:
            raw0 = xml_path.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        if "<Command" not in text:
            continue
        new_text = _rewrite_command_groups_in_text(text, fallback)
        if new_text != text:
            _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
            done.append(f"команда:{xml_path.relative_to(dump_root).as_posix()}")
    return done


def _is_self_closing_or_empty(text: str, tag: str) -> bool:
    return bool(
        re.search(rf"<{tag}\s*/>", text)
        or re.search(rf"<{tag}>\s*</{tag}>", text)
    )


def strip_dangling_form_ref_elements(dump_root: Path) -> list[str]:
    """Очищает ChoiceForm / Default*Form и т.п., если Forms/*.xml объекта нет."""
    dump_root = dump_root.resolve()
    stripped: list[str] = []
    for xml_path in dump_root.rglob("*.xml"):
        if xml_path.name.lower() == "configdumpinfo.xml":
            continue
        try:
            raw0 = xml_path.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        if ".Form." not in text:
            continue
        removed: list[str] = []

        def _repl(match: re.Match[str]) -> str:
            value = match.group(2).strip()
            if _metadata_form_file_exists(dump_root, value):
                return match.group(0)
            removed.append(value)
            return f"<{match.group(1)}/>"

        new_text = _RX_FORM_REF_ELEMENT.sub(_repl, text)
        if new_text == text or not removed:
            continue
        _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
        rel = xml_path.relative_to(dump_root).as_posix()
        stripped.append(f"{rel}: {', '.join(sorted(set(removed)))}")
    return stripped


def _copy_object_xml_from_reference(
    dump_xml: Path,
    reference_root: Path,
    folder: str,
    name: str,
    *,
    dump_format_version: str = "",
) -> bool:
    """Копирует XML объекта из эталона.

    dump_format_version пустой — байты эталона как есть (формат не конвертируется).
    Непустой — экспериментальный convert к этому формату: штамп version и свойства профиля.
    Обычная загрузка версию не передаёт.
    """
    src = reference_root / folder / f"{name}.xml"
    if not src.is_file():
        return False
    try:
        data = src.read_bytes()
    except OSError:
        return False
    try:
        dump_xml.parent.mkdir(parents=True, exist_ok=True)
    except OSError:
        return False
    ver = dump_format_version.strip()
    if not ver:
        try:
            dump_xml.write_bytes(data)
        except OSError:
            return False
        return True
    try:
        text = data.decode("utf-8-sig")
    except UnicodeDecodeError:
        try:
            dump_xml.write_bytes(data)
        except OSError:
            return False
        return True
    converted = convert_xml_to_format_version(text, ver)
    try:
        if converted is text:
            dump_xml.write_bytes(data)
        else:
            _write_dump_xml_preserving_bom(dump_xml, converted, data)
    except OSError:
        return False
    return True


def _copy_object_ext_bits_from_reference(
    dump_root: Path,
    reference_root: Path,
    folder: str,
    name: str,
    rel_paths: tuple[str, ...],
) -> list[str]:
    done: list[str] = []
    src_dir = reference_root / folder / name
    if not src_dir.is_dir():
        return done
    dst_dir = dump_root / folder / name
    for rel in rel_paths:
        src = src_dir / rel
        if not src.is_file():
            continue
        dst = dst_dir / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)
        done.append(f"эталон:{folder}/{name}/{rel}")
    return done


def _ensure_minimal_cht_attribute(xml_path: Path) -> list[str]:
    try:
        raw0 = xml_path.read_bytes()
        text = raw0.decode("utf-8-sig")
    except (OSError, UnicodeDecodeError):
        return []
    if re.search(r"<Attribute\b", text):
        return []
    attr_uuid = str(uuid.uuid4())
    attr = (
        f'\t\t\t<Attribute uuid="{attr_uuid}">\n'
        "\t\t\t\t<Properties>\n"
        "\t\t\t\t\t<Name>Значение</Name>\n"
        "\t\t\t\t\t<Synonym/>\n"
        "\t\t\t\t\t<Comment/>\n"
        "\t\t\t\t\t<Type>\n"
        "\t\t\t\t\t\t<v8:Type>xs:string</v8:Type>\n"
        "\t\t\t\t\t</Type>\n"
        "\t\t\t\t\t<PasswordMode>false</PasswordMode>\n"
        "\t\t\t\t\t<Format/>\n"
        "\t\t\t\t\t<EditFormat/>\n"
        "\t\t\t\t\t<ToolTip/>\n"
        "\t\t\t\t\t<MarkNegatives>false</MarkNegatives>\n"
        "\t\t\t\t\t<Mask/>\n"
        "\t\t\t\t\t<MultiLine>false</MultiLine>\n"
        "\t\t\t\t\t<ExtendedEdit>false</ExtendedEdit>\n"
        "\t\t\t\t\t<MinValue xsi:nil=\"true\"/>\n"
        "\t\t\t\t\t<MaxValue xsi:nil=\"true\"/>\n"
        "\t\t\t\t\t<FillFromFillingValue>false</FillFromFillingValue>\n"
        "\t\t\t\t\t<FillValue xsi:nil=\"true\"/>\n"
        "\t\t\t\t\t<FillChecking>DontCheck</FillChecking>\n"
        "\t\t\t\t\t<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>\n"
        "\t\t\t\t\t<ChoiceParameterLinks/>\n"
        "\t\t\t\t\t<ChoiceParameters/>\n"
        "\t\t\t\t\t<QuickChoice>Auto</QuickChoice>\n"
        "\t\t\t\t\t<CreateOnInput>Auto</CreateOnInput>\n"
        "\t\t\t\t\t<ChoiceForm/>\n"
        "\t\t\t\t\t<LinkByType/>\n"
        "\t\t\t\t\t<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>\n"
        "\t\t\t\t\t<Indexing>DontIndex</Indexing>\n"
        "\t\t\t\t\t<FullTextSearch>Use</FullTextSearch>\n"
        "\t\t\t\t\t<DataHistory>Use</DataHistory>\n"
        "\t\t\t\t</Properties>\n"
        "\t\t\t</Attribute>\n"
    )
    new_text = _insert_into_child_objects(text, attr)
    if not new_text or new_text == text:
        return []
    _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
    return [f"реквизитПВХ:{xml_path.name}"]


def _copy_named_object_from_reference(
    dump_root: Path,
    reference_root: Path,
    folder: str,
    name: str,
    md_tag: str,
    extra_ext: tuple[str, ...] = (),
    *,
    dump_format_version: str = "",
) -> list[str]:
    dst = dump_root / folder / f"{name}.xml"
    if not _copy_object_xml_from_reference(
        dst,
        reference_root,
        folder,
        name,
        dump_format_version=dump_format_version,
    ):
        return []
    _ensure_child_in_configuration_xml(dump_root, md_tag, name)
    rows = [f"эталон:{folder}/{name}.xml"]
    if extra_ext:
        rows.extend(
            _copy_object_ext_bits_from_reference(
                dump_root, reference_root, folder, name, extra_ext
            )
        )
    return rows


_RX_SUBSCRIPTION_HANDLER_MODULE = re.compile(
    r"<Handler>\s*CommonModule\.([А-Яа-яЁёA-Za-z0-9_]+)\."
)
_RX_CHART_OF_ACCOUNTS_REF = re.compile(
    r"<ChartOfAccounts>\s*ChartOfAccounts\.([^<\s]+)\s*</ChartOfAccounts>"
)


def repair_designer_fragment_blockers(
    dump_root: Path,
    reference_root: Path | None,
    *,
    dump_format_version: str = "",
) -> list[str]:
    """
    Добор из эталона (или удаление) того, на чём падает /LoadConfigFromFiles
    при заглушке плана счетов / подписке без модуля / пустых ТЧ справочника.
    """
    dump_root = dump_root.resolve()
    done: list[str] = []
    ref = reference_root.resolve() if reference_root else None

    ar_dir = dump_root / "AccountingRegisters"
    if ar_dir.is_dir():
        for ar_xml in ar_dir.glob("*.xml"):
            try:
                ar_text = ar_xml.read_text(encoding="utf-8-sig")
            except OSError:
                continue
            m = _RX_CHART_OF_ACCOUNTS_REF.search(ar_text)
            if not m:
                continue
            coa_name = m.group(1)
            coa_path = dump_root / "ChartsOfAccounts" / f"{coa_name}.xml"
            need_copy = not coa_path.is_file()
            if coa_path.is_file():
                try:
                    coa_text = coa_path.read_text(encoding="utf-8-sig")
                except OSError:
                    continue
                need_copy = "<AccountingFlag" not in coa_text or bool(
                    re.search(r"<MaxExtDimensionCount>\s*0\s*</MaxExtDimensionCount>", coa_text)
                )
            if not need_copy:
                continue
            if ref is None:
                continue
            copied = _copy_named_object_from_reference(
                dump_root,
                ref,
                "ChartsOfAccounts",
                coa_name,
                "ChartOfAccounts",
                extra_ext=("Ext/Predefined.xml",),
                dump_format_version=dump_format_version,
            )
            done.extend(copied)

    ev_dir = dump_root / "EventSubscriptions"
    if ev_dir.is_dir():
        for xml_path in list(ev_dir.glob("*.xml")):
            try:
                text = xml_path.read_text(encoding="utf-8-sig")
            except OSError:
                continue
            hm = _RX_SUBSCRIPTION_HANDLER_MODULE.search(text)
            if hm is None:
                if _is_self_closing_or_empty(text, "Handler"):
                    xml_path.unlink(missing_ok=True)
                    _remove_child_from_configuration_xml(
                        dump_root, "EventSubscription", xml_path.stem
                    )
                    done.append(f"удалено:EventSubscriptions/{xml_path.name}")
                continue
            mod_name = hm.group(1)
            mod_xml = dump_root / "CommonModules" / f"{mod_name}.xml"
            if mod_xml.is_file():
                continue
            copied: list[str] = []
            if ref is not None:
                copied = _copy_named_object_from_reference(
                    dump_root,
                    ref,
                    "CommonModules",
                    mod_name,
                    "CommonModule",
                    extra_ext=("Ext/Module.bsl",),
                    dump_format_version=dump_format_version,
                )
            if copied:
                done.extend(copied)
                continue
            xml_path.unlink(missing_ok=True)
            _remove_child_from_configuration_xml(dump_root, "EventSubscription", xml_path.stem)
            done.append(f"удалено:EventSubscriptions/{xml_path.name}")

    if ref is not None:
        for key in get_child_keys(dump_root):
            if not key.startswith("SessionParameter."):
                continue
            name = key.split(".", 1)[1]
            if (dump_root / "SessionParameters" / f"{name}.xml").is_file():
                continue
            done.extend(
                _copy_named_object_from_reference(
                    dump_root,
                    ref,
                    "SessionParameters",
                    name,
                    "SessionParameter",
                    dump_format_version=dump_format_version,
                )
            )

        cat_dir = dump_root / "Catalogs"
        if cat_dir.is_dir():
            for cat_xml in cat_dir.glob("*.xml"):
                done.extend(
                    _copy_object_ext_bits_from_reference(
                        dump_root,
                        ref,
                        "Catalogs",
                        cat_xml.stem,
                        ("Ext/Predefined.xml",),
                    )
                )

        cvt_dir = dump_root / "ChartsOfCharacteristicTypes"
        if cvt_dir.is_dir():
            for cvt_xml in cvt_dir.glob("*.xml"):
                done.extend(_ensure_minimal_cht_attribute(cvt_xml))

    return done


def _remove_child_from_configuration_xml(dump_root: Path, md_tag: str, name: str) -> None:
    cfg = dump_root / "Configuration.xml"
    if not cfg.is_file():
        return
    try:
        raw0 = cfg.read_bytes()
        text = raw0.decode("utf-8-sig")
    except (OSError, UnicodeDecodeError):
        return
    new_text = re.sub(
        rf"[ \t]*<{md_tag}>{re.escape(name)}</{md_tag}>\s*\r?\n?",
        "",
        text,
    )
    if new_text != text:
        _write_dump_xml_preserving_bom(cfg, new_text, raw0)


def _is_document_stub(text: str) -> bool:
    empty_children = bool(
        re.search(r"<ChildObjects\s*/>", text)
        or re.search(r"<ChildObjects>\s*</ChildObjects>", text)
    )
    return empty_children and "<Attribute" not in text and "<TabularSection" not in text


# Порядок ChildObjects корня как в выгрузке платформы (golden 2.13–2.20).
# WebSocketClient есть с 2.20; в более ранних форматах тега просто нет в файле.
_CONFIG_CHILD_TAG_ORDER: tuple[str, ...] = (
    "Language",
    "Subsystem",
    "StyleItem",
    "Style",
    "CommonPicture",
    "SessionParameter",
    "Role",
    "CommonTemplate",
    "FilterCriterion",
    "CommonModule",
    "CommonAttribute",
    "ExchangePlan",
    "XDTOPackage",
    "WebService",
    "HTTPService",
    "WSReference",
    "WebSocketClient",
    "EventSubscription",
    "ScheduledJob",
    "SettingsStorage",
    "FunctionalOption",
    "FunctionalOptionsParameter",
    "DefinedType",
    "Bot",
    "CommonCommand",
    "CommandGroup",
    "Constant",
    "CommonForm",
    "Catalog",
    "Document",
    "DocumentNumerator",
    "Sequence",
    "DocumentJournal",
    "Enum",
    "Report",
    "DataProcessor",
    "InformationRegister",
    "AccumulationRegister",
    "ChartOfCharacteristicTypes",
    "ChartOfAccounts",
    "AccountingRegister",
    "ChartOfCalculationTypes",
    "CalculationRegister",
    "BusinessProcess",
    "Task",
    "ExternalDataSource",
    "IntegrationService",
)


def _is_hierarchical_subsystem_xml(xml_path: Path, dump_root: Path) -> bool:
    """Вложенная подсистема (Subsystems/<A>/Subsystems/<B>) — не элемент ChildObjects корня."""
    try:
        rel = xml_path.relative_to(dump_root / "Subsystems")
    except ValueError:
        return False
    return len(rel.parts) > 1


def collect_objects_present_on_disk(dump_root: Path) -> dict[str, list[str]]:
    """Объекты метаданных, реально лежащие в каталоге выгрузки: {md_tag: [name, ...]}.

    Источник — файлы `<Type>/<Name>.xml` в каталоге типа. Configuration.xml и
    ConfigDumpInfo.xml не учитываются; вложенные подсистемы исключаются.
    """
    dump_root = dump_root.resolve()
    out: dict[str, list[str]] = {}
    for md_tag, folder in MD_TAG_TO_FOLDER.items():
        base = dump_root / folder
        if not base.is_dir():
            continue
        names: list[str] = []
        for xml_path in base.glob("*.xml"):
            if not xml_path.is_file():
                continue
            if md_tag == "Subsystem" and _is_hierarchical_subsystem_xml(xml_path, dump_root):
                continue
            names.append(xml_path.stem)
        if names:
            out[md_tag] = sorted(names)
    return out


def rebuild_configuration_child_objects(
    dump_root: Path,
    *,
    dry_run: bool = False,
) -> list[str]:
    """Пересобирает ChildObjects в Configuration.xml строго по файлам на диске.

    Зачем. Полный Configuration.xml источника объявляет все объекты конфигурации
    (тысячи). Инкрементальный фрагмент содержит только изменённые объекты и
    заглушки. Если оставить полный ChildObjects, конфигуратор при
    /LoadConfigFromFiles требует файл для каждого объявленного объекта
    («Файл объекта не существует»), а сборщик заглушек вынужден синтезировать
    тысячи неполных объектов, на которых Load падает («Неизвестный объект
    метаданных - InformationRegister.X.Dimension.Y» и т.п.).

    Поэтому ChildObjects корня строится из реально присутствующих файлов:
    изменённые объекты + созданные заглушки. Properties/uuid/InternalInfo
    существующего Configuration.xml сохраняются.

    Возвращает список изменений вида "<tag>.<name> (+/-)".
    """
    dump_root = dump_root.resolve()
    cfg = dump_root / "Configuration.xml"
    if not cfg.is_file():
        return []
    try:
        raw0 = cfg.read_bytes()
        text = raw0.decode("utf-8-sig")
    except (OSError, UnicodeDecodeError):
        return []

    present = collect_objects_present_on_disk(dump_root)
    wanted: set[tuple[str, str]] = {
        (tag, name) for tag, names in present.items() for name in names
    }
    # Тот же последний ChildObjects, что и при записи: файл уже прочитан, второй разбор не нужен.
    matches = list(re.finditer(r"<ChildObjects\s*/>|<ChildObjects>(.*?)</ChildObjects>", text, re.DOTALL))
    if not matches:
        return []
    hit = matches[-1]
    current_pairs: set[tuple[str, str]] = set()
    for child in re.finditer(r"<([A-Za-z][A-Za-z0-9]*)>([^<]+)</\1>", hit.group(1) or ""):
        name = html.unescape(child.group(2)).strip()
        if name:
            current_pairs.add((child.group(1), name))

    added = sorted(wanted - current_pairs)
    removed = sorted(current_pairs - wanted)
    changes = [f"{t}.{n} (+)" for t, n in added] + [f"{t}.{n} (-)" for t, n in removed]
    if not changes:
        return []

    order_index = {tag: i for i, tag in enumerate(_CONFIG_CHILD_TAG_ORDER)}
    sorted_pairs = sorted(
        wanted, key=lambda p: (order_index.get(p[0], len(_CONFIG_CHILD_TAG_ORDER)), p[0], p[1])
    )
    lines = [
        f"\t\t\t<{tag}>{html.escape(name, quote=False)}</{tag}>"
        for tag, name in sorted_pairs
    ]
    new_body = "\r\n".join(lines)
    replacement = "<ChildObjects>\r\n" + new_body + "\r\n\t\t</ChildObjects>"
    new_text = text[: hit.start()] + replacement + text[hit.end():]
    if new_text == text:
        return []

    if not dry_run:
        _write_dump_xml_preserving_bom(cfg, new_text, raw0)
    return changes


def _document_text(dump_root: Path, name: str) -> str:
    path = dump_root / "Documents" / f"{name}.xml"
    if not path.is_file():
        return ""
    try:
        return path.read_text(encoding="utf-8-sig")
    except OSError:
        return ""


def _first_document_name_in_dump(dump_root: Path) -> str:
    docs = dump_root / "Documents"
    if not docs.is_dir():
        return ""
    real: list[str] = []
    stubs: list[str] = []
    for p in sorted(docs.glob("*.xml")):
        try:
            text = p.read_text(encoding="utf-8-sig")
        except OSError:
            continue
        if _is_document_stub(text):
            stubs.append(p.stem)
        else:
            real.append(p.stem)
    if real:
        return real[0]
    return stubs[0] if stubs else ""


def _filter_journal_registered_documents(text: str, dump_root: Path) -> str:
    docs_dir = dump_root / "Documents"

    def _keep_item(match: re.Match[str]) -> str:
        full = match.group(0)
        name_m = re.search(r"Document\.([А-Яа-яЁёA-Za-z0-9_]+)", full)
        if not name_m:
            return ""
        name = name_m.group(1)
        doc_xml = docs_dir / f"{name}.xml"
        if not doc_xml.is_file():
            return ""
        doc_text = _document_text(dump_root, name)
        if not doc_text or _is_document_stub(doc_text):
            return ""
        return full

    new_text = re.sub(
        r"[ \t]*<xr:Item[^>]*>\s*Document\.[^<]+</xr:Item>\s*\r?\n?",
        _keep_item,
        text,
    )
    if re.search(r"<RegisteredDocuments>\s*</RegisteredDocuments>", new_text) or re.search(
        r"<RegisteredDocuments\s*/>", new_text
    ):
        doc_name = _first_document_name_in_dump(dump_root)
        if doc_name:
            block = (
                "<RegisteredDocuments>\n"
                f'\t\t\t\t<xr:Item xsi:type="xr:MDObjectRef">Document.{doc_name}</xr:Item>\n'
                "\t\t\t</RegisteredDocuments>"
            )
            new_text = re.sub(r"<RegisteredDocuments\s*/>", block, new_text)
            new_text = re.sub(
                r"<RegisteredDocuments>\s*</RegisteredDocuments>",
                block,
                new_text,
            )
    return new_text


def _task_xml_is_usable(text: str) -> bool:
    return bool(text) and "<Task" in text


def _read_task_xml(dump_root: Path, name: str) -> str:
    path = dump_root / "Tasks" / f"{name}.xml"
    if not path.is_file():
        return ""
    try:
        return path.read_text(encoding="utf-8-sig")
    except OSError:
        return ""


def _parse_bp_task_name(text: str) -> str:
    task_m = re.search(r"<Task>([^<]+)</Task>", text)
    if not task_m:
        return ""
    tm = re.search(r"Task\.([А-Яа-яЁёA-Za-z0-9_]+)", task_m.group(1))
    return tm.group(1) if tm else ""


def _ensure_named_task(
    dump_root: Path,
    reference_root: Path | None,
    task_name: str,
    done: list[str],
    *,
    dump_format_version: str = "",
) -> bool:
    """Задача БП должна лежать во фрагменте. Если файла нет — берём XML из эталона."""
    if not task_name:
        return False
    if _task_xml_is_usable(_read_task_xml(dump_root, task_name)):
        return True
    if reference_root is None:
        return False
    dst = dump_root / "Tasks" / f"{task_name}.xml"
    if not _copy_object_xml_from_reference(
        dst,
        reference_root,
        "Tasks",
        task_name,
        dump_format_version=dump_format_version,
    ):
        return False
    if not _task_xml_is_usable(_read_task_xml(dump_root, task_name)):
        return False
    done.append(f"эталон:Tasks/{task_name}.xml")
    rebuild_configuration_child_objects(dump_root)
    return True


def _repair_business_process_task(
    dump_root: Path,
    xml_path: Path,
    text: str,
    raw0: bytes,
    reference_root: Path | None,
    done: list[str],
    *,
    dump_format_version: str = "",
) -> str:
    """Оставляет задачу, на которую ссылается БП. Чужую задачу фрагмента не подставляет.

    Пустой <Task/> — штатная выгрузка платформы (golden 2.13–2.20), такой процесс не ломаем.
    «missing» только если имя задачи есть, а файла нет ни во фрагменте, ни в эталоне.
    """
    del xml_path, raw0
    task_name = _parse_bp_task_name(text)
    if not task_name:
        return "ok"
    if _ensure_named_task(
        dump_root,
        reference_root,
        task_name,
        done,
        dump_format_version=dump_format_version,
    ):
        return "ok"
    return "missing"


def _repair_input_by_string_text(text: str) -> str:
    code_len = 0
    m_code_len = _RX_CATALOG_CODE_LENGTH.search(text)
    if m_code_len:
        code_len = int(m_code_len.group(1))
    desc_len = 0
    m_desc_len = _RX_CATALOG_DESCRIPTION_LENGTH.search(text)
    if m_desc_len:
        desc_len = int(m_desc_len.group(1))
    # В формате 2.20 стандартные реквизиты Code/Description не пишутся в XML
    # (они неявные) — наличие проверяем по CodeLength/DescriptionLength.
    def _keep_field(match: re.Match[str]) -> str:
        field = match.group(1).strip()
        if field.endswith(".StandardAttribute.Code"):
            if code_len <= 0:
                return ""
        if field.endswith(".StandardAttribute.Description"):
            if desc_len <= 0:
                return ""
        attr_m = re.search(r"\.Attribute\.([А-Яа-яЁёA-Za-z0-9_]+)$", field)
        if attr_m and not re.search(rf"<Name>{re.escape(attr_m.group(1))}</Name>", text):
            return ""
        return match.group(0)

    return _RX_INPUT_BY_STRING_FIELD.sub(_keep_field, text)


def _register_keys_used_as_recorder(dump_root: Path) -> set[tuple[str, str]]:
    used: set[tuple[str, str]] = set()
    rx = re.compile(
        r"((?:Accumulation|Information|Accounting|Calculation)Register)\."
        r"([А-Яа-яЁёA-Za-z0-9_]+)"
    )
    docs = dump_root / "Documents"
    if not docs.is_dir():
        return used
    for p in docs.glob("*.xml"):
        try:
            text = p.read_text(encoding="utf-8-sig")
        except OSError:
            continue
        block_m = re.search(r"(?s)<RegisterRecords>(.*?)</RegisterRecords>", text)
        if not block_m:
            continue
        for m in rx.finditer(block_m.group(1)):
            used.add((m.group(1), m.group(2)))
    return used


def _add_register_to_document_records(
    dump_root: Path,
    document_name: str,
    kind: str,
    register_name: str,
) -> bool:
    path = dump_root / "Documents" / f"{document_name}.xml"
    if not path.is_file():
        return False
    try:
        raw0 = path.read_bytes()
        text = raw0.decode("utf-8-sig")
    except (OSError, UnicodeDecodeError):
        return False
    ref = f"{kind}.{register_name}"
    block_m = re.search(r"(?s)<RegisterRecords>(.*?)</RegisterRecords>", text)
    if block_m and ref in block_m.group(1):
        return False
    item = f'\t\t\t\t<xr:Item xsi:type="xr:MDObjectRef">{ref}</xr:Item>\n'
    if re.search(r"<RegisterRecords\s*/>", text):
        new_text = re.sub(
            r"<RegisterRecords\s*/>",
            f"<RegisterRecords>\n{item}\t\t\t</RegisterRecords>",
            text,
            count=1,
        )
    elif "</RegisterRecords>" in text:
        new_text = text.replace("</RegisterRecords>", item + "\t\t\t</RegisterRecords>", 1)
    else:
        child_at = text.find("<ChildObjects")
        head = text if child_at < 0 else text[:child_at]
        props_end = head.rfind("</Properties>")
        if props_end < 0:
            return False
        block = f"<RegisterRecords>\n{item}\t\t\t</RegisterRecords>\n\t\t\t"
        new_text = text[:props_end] + block + text[props_end:]
    if new_text == text:
        return False
    if "<Posting>Deny</Posting>" in new_text:
        new_text = new_text.replace("<Posting>Deny</Posting>", "<Posting>Allow</Posting>", 1)
    _write_dump_xml_preserving_bom(path, new_text, raw0)
    return True


def _present_metadata_keys(dump_root: Path) -> set[str]:
    present = set(get_child_keys(dump_root))
    for tag, folder in MD_TAG_TO_FOLDER.items():
        base = dump_root / folder
        if not base.is_dir():
            continue
        for xml_path in base.glob("*.xml"):
            present.add(f"{tag}.{xml_path.stem}")
    return present


def _cfg_type_is_present(prefix: str, name: str, present: set[str]) -> bool:
    tag = CFG_PREFIX_TO_TAG.get(prefix)
    if tag is None:
        return True
    return f"{tag}.{name}" in present


def _md_value_is_present(value: str, present: set[str]) -> bool:
    pair = _pair_from_md_object_ref(value.strip())
    if pair is None:
        return True
    return f"{pair[0]}.{pair[1]}" in present


def _clear_tag_if_unknown_md(text: str, tag: str, present: set[str]) -> str:
    def _repl(match: re.Match[str]) -> str:
        if _md_value_is_present(match.group(1), present):
            return match.group(0)
        return f"<{tag}/>"

    return re.sub(rf"<{tag}>([^<]+)</{tag}>", _repl, text)


def _design_time_ref_is_present(value: str, dump_root: Path, present: set[str]) -> bool:
    raw = value.strip()
    pair = _pair_from_md_object_ref(raw)
    if pair is None:
        return True
    if f"{pair[0]}.{pair[1]}" not in present:
        return False
    parts = raw.split(".")
    if len(parts) < 3:
        return True
    predefined_name = parts[2]
    if predefined_name == "EmptyRef":
        return True
    folder = MD_TAG_TO_FOLDER.get(pair[0])
    if not folder:
        return True
    pred_path = dump_root / folder / pair[1] / "Ext" / "Predefined.xml"
    if not pred_path.is_file():
        return False
    try:
        pred_text = pred_path.read_text(encoding="utf-8-sig")
    except OSError:
        return False
    return f"<Name>{predefined_name}</Name>" in pred_text


def _sanitize_unknown_refs_in_text(text: str, present: set[str], dump_root: Path) -> str:
    def _type_repl(match: re.Match[str]) -> str:
        if _cfg_type_is_present(match.group(1), match.group(2), present):
            return match.group(0)
        return "<v8:Type>xs:string</v8:Type>"

    new_text = re.sub(
        r"<v8:Type>cfg:(\w+)\.([А-Яа-яЁёA-Za-z0-9_]+)</v8:Type>",
        _type_repl,
        text,
    )

    def _typeset_repl(match: re.Match[str]) -> str:
        prefix, name = match.group(1), match.group(2)
        if _cfg_type_is_present(prefix, name, present):
            return match.group(0)
        return ""

    new_text = re.sub(
        r"\s*<v8:TypeSet>cfg:(\w+)\.([А-Яа-яЁёA-Za-z0-9_]+)</v8:TypeSet>",
        _typeset_repl,
        new_text,
    )
    for tag in (
        "Addressing",
        "MainAddressingAttribute",
        "CurrentPerformer",
        "AddressingDimension",
    ):
        new_text = _clear_tag_if_unknown_md(new_text, tag, present)
    if (
        re.search(r"<Addressing\s*/>", new_text)
        or re.search(r"<Addressing>\s*</Addressing>", new_text)
    ):
        new_text = re.sub(
            r"(?s)\s*<AddressingAttribute\s+uuid=\"[^\"]*\">.*?</AddressingAttribute>",
            "",
            new_text,
        )

    def _item_repl(match: re.Match[str]) -> str:
        if _md_value_is_present(match.group(1), present):
            return match.group(0)
        return ""

    new_text = re.sub(
        r"[ \t]*<xr:Item[^>]*>\s*([^<]+)\s*</xr:Item>\s*\r?\n?",
        _item_repl,
        new_text,
    )

    def _fill_value_repl(match: re.Match[str]) -> str:
        if _design_time_ref_is_present(match.group(1), dump_root, present):
            return match.group(0)
        return '<FillValue xsi:nil="true"/>'

    new_text = re.sub(
        r"<FillValue\s+xsi:type=\"xr:DesignTimeRef\">([^<]+)</FillValue>",
        _fill_value_repl,
        new_text,
    )
    return new_text


def _sanitize_unknown_refs_in_dump(dump_root: Path) -> list[str]:
    present = _present_metadata_keys(dump_root)
    done: list[str] = []
    skip_names = frozenset({"configuration.xml", "configdumpinfo.xml"})
    for xml_path in dump_root.rglob("*.xml"):
        if xml_path.name.lower() in skip_names:
            continue
        parts = {p.lower() for p in xml_path.parts}
        if "forms" in parts or "templates" in parts:
            continue
        try:
            raw0 = xml_path.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        new_text = _sanitize_unknown_refs_in_text(text, present, dump_root)
        if new_text != text:
            _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
            done.append(f"неизвестныеСсылки:{xml_path.relative_to(dump_root).as_posix()}")
    return done


_RX_INTERFACE_COMMAND_REF = re.compile(
    r"^("
    + "|".join(sorted(MD_TAG_TO_FOLDER, key=len, reverse=True))
    + r")\.([А-Яа-яЁёA-Za-z0-9_]+)\.(StandardCommand|Command)\.([А-Яа-яЁёA-Za-z0-9_]+)$"
)
_RX_COMMAND_INTERFACE_BLOCK = re.compile(
    r"[ \t]*<Command name=\"([^\"]+)\">.*?</Command>\s*\r?\n?",
    re.DOTALL,
)


def _object_has_child_command(dump_root: Path, tag: str, name: str, command_name: str) -> bool:
    folder = MD_TAG_TO_FOLDER.get(tag)
    if not folder:
        return False
    if (dump_root / folder / name / "Commands" / f"{command_name}.xml").is_file():
        return True
    obj_xml = dump_root / folder / f"{name}.xml"
    if not obj_xml.is_file():
        return False
    try:
        text = obj_xml.read_text(encoding="utf-8-sig")
    except OSError:
        return False
    return bool(
        re.search(
            rf"<Command\b[^>]*>\s*<Properties>\s*<Name>{re.escape(command_name)}</Name>",
            text,
        )
    )


def _standard_command_available(dump_root: Path, tag: str, name: str) -> bool:
    folder = MD_TAG_TO_FOLDER.get(tag)
    if not folder:
        return False
    obj_xml = dump_root / folder / f"{name}.xml"
    if not obj_xml.is_file():
        return False
    try:
        text = obj_xml.read_text(encoding="utf-8-sig")
    except OSError:
        return False
    if "<UseStandardCommands>false</UseStandardCommands>" in text:
        return False
    if tag == "CommonForm":
        return (dump_root / folder / name / "Ext" / "Form.xml").is_file()
    return True


def _metadata_flag_is_true(dump_root: Path, tag: str, name: str, flag: str) -> bool:
    folder = MD_TAG_TO_FOLDER.get(tag)
    if not folder:
        return False
    path = dump_root / folder / f"{name}.xml"
    if not path.is_file():
        return False
    try:
        text = path.read_text(encoding="utf-8-sig")
    except OSError:
        return False
    return f"<{flag}>true</{flag}>" in text


def _object_has_nonempty_based_on(dump_root: Path, tag: str, name: str) -> bool:
    folder = MD_TAG_TO_FOLDER.get(tag)
    if not folder:
        return False
    path = dump_root / folder / f"{name}.xml"
    if not path.is_file():
        return False
    try:
        text = path.read_text(encoding="utf-8-sig")
    except OSError:
        return False
    block = re.search(r"<BasedOn>(.*?)</BasedOn>", text, re.DOTALL)
    if not block:
        return False
    return bool(
        re.search(
            r"[A-Za-zА-Яа-яЁё_][A-Za-zА-Яа-яЁё0-9_]*\.[A-Za-zА-Яа-яЁё_][A-Za-zА-Яа-яЁё0-9_]*",
            block.group(1),
        )
    )


def _interface_command_is_available(dump_root: Path, command_ref: str) -> bool:
    raw = command_ref.strip()
    if raw.startswith("CommonCommand."):
        name = raw.split(".", 1)[1].split(".", 1)[0].strip()
        return bool(name) and (dump_root / "CommonCommands" / f"{name}.xml").is_file()
    m = _RX_INTERFACE_COMMAND_REF.match(raw)
    if m is None:
        return True
    tag, name, kind, command_name = m.group(1), m.group(2), m.group(3), m.group(4)
    if kind == "StandardCommand":
        if not _standard_command_available(dump_root, tag, name):
            return False
        if command_name == "CreateFolder":
            return _metadata_flag_is_true(dump_root, tag, name, "Hierarchical")
        if command_name == "CreateBasedOn":
            return _object_has_nonempty_based_on(dump_root, tag, name)
        return True
    return _object_has_child_command(dump_root, tag, name, command_name)


def _form_command_name_is_available(dump_root: Path, value: str) -> bool:
    v = value.strip()
    if not v or v == "0":
        return True
    if v.startswith(("Form.Command.", "Form.StandardCommand.", "Form.Item.")):
        return True
    if re.match(r"^\d+(:[0-9a-fA-F-]+)?$", v):
        return True
    return _interface_command_is_available(dump_root, v)


_RX_FORM_COMMAND_CONTROL = re.compile(
    r"[ \t]*<(Button|Popup)\b[^>]*>(?:(?!</\1>).)*</\1>[ \t]*\r?\n?",
    re.DOTALL,
)


def _strip_unavailable_form_command_names(dump_root: Path) -> list[str]:
    """Убирает кнопки и пункты командного интерфейса формы с недоступной командой."""
    done: list[str] = []
    item_rx = re.compile(
        r"[ \t]*<Item\b[^>]*>(?:(?!</Item>).)*</Item>[ \t]*\r?\n?",
        re.DOTALL,
    )
    for xml_path in dump_root.rglob("Form.xml"):
        try:
            raw0 = xml_path.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        if "<CommandName>" not in text and "<Command>" not in text and "<Command " not in text:
            continue

        def _ctrl_repl(match: re.Match[str]) -> str:
            block = match.group(0)
            names = re.findall(r"<CommandName>\s*([^<]+?)\s*</CommandName>", block)
            if names and any(not _form_command_name_is_available(dump_root, n) for n in names):
                return ""
            return block

        def _item_repl(match: re.Match[str]) -> str:
            cmds = re.findall(r"<Command>([^<]+)</Command>", match.group(0))
            if cmds and any(not _form_command_name_is_available(dump_root, c) for c in cmds):
                return ""
            return match.group(0)

        def _named_repl(match: re.Match[str]) -> str:
            if _interface_command_is_available(dump_root, match.group(1)):
                return match.group(0)
            return ""

        new_text = _RX_FORM_COMMAND_CONTROL.sub(_ctrl_repl, text)
        new_text = item_rx.sub(_item_repl, new_text)
        new_text = _RX_COMMAND_INTERFACE_BLOCK.sub(_named_repl, new_text)
        if new_text != text:
            _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
            done.append(f"командыФормы:{xml_path.relative_to(dump_root).as_posix()}")
    return done


def _command_group_exists(dump_root: Path, value: str) -> bool:
    raw = value.strip()
    if not raw.startswith("CommandGroup."):
        return True
    name = raw.split(".", 1)[1]
    return (dump_root / "CommandGroups" / f"{name}.xml").is_file()


def _ensure_referenced_command_groups(
    dump_root: Path,
    reference_root: Path | None,
    *,
    dump_format_version: str = "",
) -> list[str]:
    done: list[str] = []
    names: set[str] = set()
    for xml_path in dump_root.rglob("CommandInterface.xml"):
        try:
            text = xml_path.read_text(encoding="utf-8-sig")
        except OSError:
            continue
        names.update(re.findall(r"CommandGroup\.([А-Яа-яЁёA-Za-z0-9_]+)", text))
    if reference_root is None:
        return done
    for name in sorted(names):
        if (dump_root / "CommandGroups" / f"{name}.xml").is_file():
            continue
        copied = _copy_named_object_from_reference(
            dump_root,
            reference_root,
            "CommandGroups",
            name,
            "CommandGroup",
            dump_format_version=dump_format_version,
        )
        if copied:
            done.extend(copied)
    return done


def _strip_missing_role_mentions(dump_root: Path) -> list[str]:
    """Убирает Role.* из видимости команд и состава подсистем, если роли нет в выгрузке."""
    done: list[str] = []
    value_rx = re.compile(
        r"[ \t]*<xr:Value name=\"Role\.([^\"]+)\">[^<]*</xr:Value>\s*\r?\n?"
    )
    item_rx = re.compile(
        r"[ \t]*<xr:Item[^>]*>\s*Role\.([А-Яа-яЁёA-Za-z0-9_]+)\s*</xr:Item>\s*\r?\n?"
    )

    def _keep(name: str) -> bool:
        return (dump_root / "Roles" / f"{name}.xml").is_file()

    for xml_path in dump_root.rglob("*.xml"):
        if xml_path.name.lower() == "configuration.xml":
            continue
        try:
            raw0 = xml_path.read_bytes()
        except OSError:
            continue
        if b"Role." not in raw0:
            continue
        try:
            text = raw0.decode("utf-8-sig")
        except UnicodeDecodeError:
            continue
        new_text = value_rx.sub(lambda m: m.group(0) if _keep(m.group(1)) else "", text)
        new_text = item_rx.sub(lambda m: m.group(0) if _keep(m.group(1)) else "", new_text)
        if new_text != text:
            _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
            done.append(f"роли:{xml_path.relative_to(dump_root).as_posix()}")
    return done


def _strip_unavailable_command_interface(dump_root: Path) -> list[str]:
    done: list[str] = []
    for xml_path in dump_root.rglob("CommandInterface.xml"):
        try:
            raw0 = xml_path.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue

        def _cmd_repl(match: re.Match[str]) -> str:
            if _interface_command_is_available(dump_root, match.group(1)):
                return match.group(0)
            return ""

        new_text = _RX_COMMAND_INTERFACE_BLOCK.sub(_cmd_repl, text)

        def _group_line_repl(match: re.Match[str]) -> str:
            if _command_group_exists(dump_root, match.group(1)):
                return match.group(0)
            return ""

        new_text = re.sub(
            r"[ \t]*<Group>(CommandGroup\.[^<]+)</Group>\s*\r?\n?",
            _group_line_repl,
            new_text,
        )
        new_text = re.sub(
            r"<CommandGroup>(CommandGroup\.[^<]+)</CommandGroup>",
            lambda m: m.group(0)
            if _command_group_exists(dump_root, m.group(1))
            else "<CommandGroup>FormCommandBarImportant</CommandGroup>",
            new_text,
        )
        if new_text != text:
            _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
            done.append(f"командыИнтерфейса:{xml_path.relative_to(dump_root).as_posix()}")
    done.extend(_strip_missing_role_mentions(dump_root))
    done.extend(_strip_unavailable_form_command_names(dump_root))
    return done


_RX_CHT_PREDEFINED_REF = re.compile(
    r"ChartOfCharacteristicTypes\.([А-Яа-яЁёA-Za-z0-9_]+)\.([А-Яа-яЁёA-Za-z0-9_]+)"
)
_CHT_PREDEFINED_CHILD_TOKENS = frozenset(
    {
        "Attribute",
        "TabularSection",
        "Form",
        "Command",
        "Template",
        "StandardCommand",
        "AccountingFlag",
        "ExtDimensionAccountingFlag",
        "ExtDimensionType",
    }
)
_RX_EXT_DIMENSION_TYPE_BLOCK = re.compile(
    r"[ \t]*<ExtDimensionType name=\"([^\"]+)\">.*?</ExtDimensionType>\s*\r?\n?",
    re.DOTALL,
)


_CHT_PREDEFINED_STRING_TYPE = "<v8:Type>xs:string</v8:Type>"


def _ensure_xs_string_in_cht_plan_type(cht_text: str) -> str:
    props_m = re.search(r"<Properties>(.*?)</Properties>", cht_text, re.DOTALL)
    if props_m is None:
        return cht_text
    props = props_m.group(1)
    type_m = re.search(r"<Type>(.*?)</Type>", props, re.DOTALL)
    if type_m is None:
        return cht_text
    inner = type_m.group(1)
    if "xs:string" in inner:
        return cht_text
    new_inner = inner.rstrip() + "\n\t\t\t\t<v8:Type>xs:string</v8:Type>\n\t\t\t"
    new_props = props[: type_m.start()] + "<Type>" + new_inner + "</Type>" + props[type_m.end() :]
    return cht_text[: props_m.start(1)] + new_props + cht_text[props_m.end(1) :]


def _collect_cht_predefined_ref_names(dump_root: Path) -> dict[str, set[str]]:
    needed: dict[str, set[str]] = {}
    for xml_path in dump_root.rglob("*.xml"):
        if xml_path.name.lower() in {"configuration.xml", "configdumpinfo.xml"}:
            continue
        parts_lower = [p.lower() for p in xml_path.parts]
        if "chartsofcharacteristictypes" in parts_lower and xml_path.name.lower() == "predefined.xml":
            continue
        try:
            text = xml_path.read_text(encoding="utf-8-sig")
        except OSError:
            continue
        if "ChartOfCharacteristicTypes." not in text:
            continue
        for cht_name, item_name in _RX_CHT_PREDEFINED_REF.findall(text):
            if item_name in _CHT_PREDEFINED_CHILD_TOKENS:
                continue
            needed.setdefault(cht_name, set()).add(item_name)
    return needed


def _write_minimal_cht_predefined(
    pred_path: Path,
    item_names: set[str],
    type_inner: str,
    dump_root: Path | None = None,
) -> None:
    items: list[str] = []
    for name in sorted(item_names):
        items.append(
            "\t<Item id=\"" + str(uuid.uuid4()) + "\">\n"
            f"\t\t<Name>{name}</Name>\n"
            "\t\t<Code/>\n"
            f"\t\t<Description>{name}</Description>\n"
            f"\t\t<Type>\n\t\t\t{type_inner}\n\t\t</Type>\n"
            "\t\t<IsFolder>false</IsFolder>\n"
            "\t</Item>"
        )
    # …/ChartsOfCharacteristicTypes/<Name>/Ext/Predefined.xml → dump_root = parents[3]
    root_for_fmt = dump_root
    if root_for_fmt is None:
        root_for_fmt = pred_path.parents[3] if len(pred_path.parents) >= 4 else pred_path.parent
    fmt = detect_dump_format_version(root_for_fmt)
    text = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<PredefinedData xmlns="http://v8.1c.ru/8.3/xcf/predef" '
        'xmlns:v8="http://v8.1c.ru/8.1/data/core" '
        'xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" '
        'xmlns:xs="http://www.w3.org/2001/XMLSchema" '
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
        f'xsi:type="PlanOfCharacteristicKindPredefinedItems" version="{fmt}">\n'
        + "\n".join(items)
        + "\n</PredefinedData>\n"
    )
    pred_path.parent.mkdir(parents=True, exist_ok=True)
    pred_path.write_text(text, encoding="utf-8")


def _cht_predefined_type_block(cht_text: str) -> str:
    """Тип предопределённого элемента — подмножество Type плана, с теми же квалификаторами строки."""
    fallback = (
        "<Type>\n\t\t\t<v8:Type>xs:string</v8:Type>\n"
        "\t\t\t<v8:StringQualifiers>\n"
        "\t\t\t\t<v8:Length>150</v8:Length>\n"
        "\t\t\t\t<v8:AllowedLength>Variable</v8:AllowedLength>\n"
        "\t\t\t</v8:StringQualifiers>\n\t\t</Type>"
    )
    props_m = re.search(r"<Properties>(.*?)</Properties>", cht_text, re.DOTALL)
    blob = props_m.group(1) if props_m else ""
    cut = blob.find("<StandardAttributes")
    head = blob if cut < 0 else blob[:cut]
    type_m = re.search(r"(?s)<Type>.*?</Type>", head)
    if not type_m or "xs:string" not in type_m.group(0):
        return fallback
    block = type_m.group(0)
    if "cfg:" not in block:
        return block
    quals = re.search(r"(?s)<v8:StringQualifiers>.*?</v8:StringQualifiers>", block)
    if quals:
        return (
            "<Type>\n\t\t\t<v8:Type>xs:string</v8:Type>\n\t\t\t"
            + quals.group(0)
            + "\n\t\t</Type>"
        )
    return "<Type>\n\t\t\t<v8:Type>xs:string</v8:Type>\n\t\t</Type>"


_RX_ABSENT_CFG_V8_TYPE = re.compile(
    r"[ \t]*<v8:Type(?:\s[^>]*)?>(?:cfg:|d\d+p\d+:)"
    r"(\w+)\.([А-Яа-яЁёA-Za-z0-9_]+)</v8:Type>[ \t]*\r?\n?"
)


def _strip_absent_cfg_v8_types(text: str, present: set[str]) -> str:
    """Убирает cfg:/dNpN: типы, объекта которых нет во фрагменте."""

    def _drop(match: re.Match[str]) -> str:
        if _cfg_type_is_present(match.group(1), match.group(2), present):
            return match.group(0)
        return ""

    new_text = _RX_ABSENT_CFG_V8_TYPE.sub(_drop, text)

    def _fill_empty_type(match: re.Match[str]) -> str:
        if "<v8:Type" in match.group(1):
            return match.group(0)
        return "<Type>\n\t\t\t<v8:Type>xs:string</v8:Type>\n\t\t</Type>"

    return re.sub(r"<Type>(.*?)</Type>", _fill_empty_type, new_text, flags=re.DOTALL)


def _clear_absent_characteristic_ext_values(text: str, present: set[str]) -> str:
    def _repl(match: re.Match[str]) -> str:
        value = match.group(1).strip()
        if not value or _md_value_is_present(value, present):
            return match.group(0)
        return "<CharacteristicExtValues/>"

    return re.sub(
        r"<CharacteristicExtValues>([^<]*)</CharacteristicExtValues>",
        _repl,
        text,
    )


def _align_cht_predefined_with_plan_type(
    dump_root: Path,
    reference_root: Path | None,
    *,
    dump_format_version: str = "",
) -> list[str]:
    """
    Эталонный Predefined на полном Type плана падает: конфигуратор отбрасывает
    cfg:* объектов, которых нет во фрагменте, и сравнивает уже суженный Type
    с элементами. Такие типы снимаются с плана. Predefined нужен только если на
    ChartOfCharacteristicTypes.X.Имя есть ссылка. Тип элементов — xs:string,
    в Type плана тоже добавляется xs:string, чтобы элемент был подмножеством.
    """
    done: list[str] = []
    cht_dir = dump_root / "ChartsOfCharacteristicTypes"
    if not cht_dir.is_dir():
        return done
    present = _present_metadata_keys(dump_root)
    needed = _collect_cht_predefined_ref_names(dump_root)
    for xml_path in cht_dir.glob("*.xml"):
        pred = cht_dir / xml_path.stem / "Ext" / "Predefined.xml"
        try:
            raw_cht = xml_path.read_bytes()
            cht_text = raw_cht.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        # Синтетическая заглушка ПВХ (только xs:string, без реального Type плана и
        # без EmptyRef) ломает загрузку: «Тип предопределенного вида характеристики
        # не соответствует типу плана вида характеристики (EmptyRef)». Если на план
        # есть ссылка и есть эталон — берём его XML целиком.
        if (
            xml_path.stem in needed
            and reference_root is not None
            and _is_synthetic_cht_stub(cht_text)
        ):
            if _copy_object_xml_from_reference(
                xml_path,
                reference_root,
                "ChartsOfCharacteristicTypes",
                xml_path.stem,
                dump_format_version=dump_format_version,
            ):
                done.append(f"эталон:ChartsOfCharacteristicTypes/{xml_path.name}")
                try:
                    raw_cht = xml_path.read_bytes()
                    cht_text = raw_cht.decode("utf-8-sig")
                except (OSError, UnicodeDecodeError):
                    continue
        cleaned = _clear_absent_characteristic_ext_values(
            _strip_absent_cfg_v8_types(cht_text, present),
            present,
        )
        if cleaned != cht_text:
            _write_dump_xml_preserving_bom(xml_path, cleaned, raw_cht)
            done.append(f"типПВХсрез:{xml_path.name}")
            cht_text = cleaned
            raw_cht = xml_path.read_bytes()
        if xml_path.stem not in needed:
            if pred.is_file():
                pred.unlink()
                done.append(f"предопрПВХ:{pred.relative_to(dump_root).as_posix()}")
            continue
        new_cht = _ensure_xs_string_in_cht_plan_type(cht_text)
        if new_cht != cht_text:
            _write_dump_xml_preserving_bom(xml_path, new_cht, raw_cht)
            done.append(f"типПВХстрока:{xml_path.name}")
        type_block = _cht_predefined_type_block(new_cht)
        type_inner_m = re.search(r"(?s)<Type>(.*)</Type>", type_block)
        type_inner = type_inner_m.group(1).strip() if type_inner_m else _CHT_PREDEFINED_STRING_TYPE
        if reference_root is not None:
            ref_pred = (
                reference_root
                / "ChartsOfCharacteristicTypes"
                / xml_path.stem
                / "Ext"
                / "Predefined.xml"
            )
            if ref_pred.is_file():
                done.extend(
                    _copy_object_ext_bits_from_reference(
                        dump_root,
                        reference_root,
                        "ChartsOfCharacteristicTypes",
                        xml_path.stem,
                        ("Ext/Predefined.xml",),
                    )
                )
        if not pred.is_file():
            _write_minimal_cht_predefined(
                pred, needed[xml_path.stem], type_inner, dump_root=dump_root
            )
            done.append(f"предопрПВХсозд:{pred.relative_to(dump_root).as_posix()}")
            continue
        try:
            raw0 = pred.read_bytes()
            pred_text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        new_text = re.sub(r"(?s)<Type>.*?</Type>", lambda _m: type_block, pred_text)
        if new_text != pred_text:
            _write_dump_xml_preserving_bom(pred, new_text, raw0)
            done.append(f"предопрПВХтип:{pred.relative_to(dump_root).as_posix()}")
    return done


def _is_synthetic_cht_stub(cht_text: str) -> bool:
    """Синтетическая заглушка ПВХ: Type только xs:string, без cfg:* и без EmptyRef."""
    if "cfg:" in cht_text:
        return False
    if "EmptyRef" in cht_text:
        return False
    return bool(
        re.search(
            r"<Type>\s*<v8:Type>xs:string</v8:Type>\s*<v8:StringQualifiers>",
            cht_text,
        )
    )


def _strip_unavailable_ext_dimension_types(dump_root: Path) -> list[str]:
    done: list[str] = []
    present = _present_metadata_keys(dump_root)
    for xml_path in dump_root.rglob("*.xml"):
        if xml_path.name.lower() in {"configuration.xml", "configdumpinfo.xml"}:
            continue
        try:
            raw0 = xml_path.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        if "<ExtDimensionType" not in text:
            continue

        def _repl(match: re.Match[str]) -> str:
            if _design_time_ref_is_present(match.group(1), dump_root, present):
                return match.group(0)
            return ""

        new_text = _RX_EXT_DIMENSION_TYPE_BLOCK.sub(_repl, text)
        if new_text != text:
            _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
            done.append(f"субконто:{xml_path.relative_to(dump_root).as_posix()}")
    return done


_FRAGMENT_REGISTRAR_DOCUMENT = "РегистраторФрагмента"
_FILTER_CONTENT_DOCUMENT = "ОтборФрагмента"
_FILTER_CONTENT_ATTRIBUTE = "ПолеОтбора"

_RX_COMMON_MODULE_CALL = re.compile(
    r"<(MethodName|Handler)>\s*CommonModule\.([А-Яа-яЁёA-Za-z0-9_]+)\.([А-Яа-яЁёA-Za-z0-9_]+)\s*</\1>"
)
_RX_BSL_ROUTINE = re.compile(
    r"(?im)^[ \t]*(?:Процедура|Функция|Procedure|Function)\s+"
    r"([А-Яа-яЁёA-Za-z_][А-Яа-яЁёA-Za-z0-9_]*)\b"
)
_RX_FORM_DATA_PATH = re.compile(
    r"<DataPath[^>]*>\s*([^<]+?)\s*</DataPath>",
    re.IGNORECASE,
)
_RX_FORM_CONTROL_WITH_DATAPATH = re.compile(
    r"[ \t]*<(LabelField|InputField|CheckBoxField|PictureField|RadioButtonField|CalendarField)\b[^>]*>"
    r"(?:(?!</\1>).)*</\1>[ \t]*\r?\n?",
    re.DOTALL,
)
_JOURNAL_ALWAYS_FIELDS = frozenset(
    {
        "Ref",
        "Date",
        "Number",
        "Posted",
        "DeletionMark",
        "Type",
        "Ссылка",
        "Дата",
        "Номер",
        "Проведен",
        "ПометкаУдаления",
        "Тип",
    }
)
_DL_SYNTH_FOLDERS = {
    "BusinessProcess": "BusinessProcesses",
    "Task": "Tasks",
    "ChartOfCharacteristicTypes": "ChartsOfCharacteristicTypes",
}
_REPORT_FORM_TYPE_BY_PROP = {
    "DefaultForm": "Main",
    "AuxiliaryForm": "Main",
    "DefaultObjectForm": "Main",
    "DefaultListForm": "Main",
    "DefaultChoiceForm": "Main",
    "DefaultSettingsForm": "Settings",
    "AuxiliarySettingsForm": "Settings",
    "DefaultVariantForm": "Variant",
    "AuxiliaryVariantForm": "Variant",
}
_RX_COMMON_FORM_PROP = re.compile(
    r"<(" + "|".join(_REPORT_FORM_TYPE_BY_PROP) + r")>\s*CommonForm\.([А-Яа-яЁёA-Za-z0-9_]+)\s*</\1>"
)


def _write_utf8_bom(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    data = text.encode("utf-8")
    if not data.startswith(b"\xef\xbb\xbf"):
        data = b"\xef\xbb\xbf" + data
    path.write_bytes(data)


def _meta_xmlns(fmt: str) -> str:
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" '
        'xmlns:app="http://v8.1c.ru/8.2/managed-application/core" '
        'xmlns:cfg="http://v8.1c.ru/8.1/data/enterprise/current-config" '
        'xmlns:cmi="http://v8.1c.ru/8.2/managed-application/cmi" '
        'xmlns:ent="http://v8.1c.ru/8.1/data/enterprise" '
        'xmlns:lf="http://v8.1c.ru/8.2/managed-application/logform" '
        'xmlns:style="http://v8.1c.ru/8.1/data/ui/style" '
        'xmlns:sys="http://v8.1c.ru/8.1/data/ui/fonts/system" '
        'xmlns:v8="http://v8.1c.ru/8.1/data/core" '
        'xmlns:v8ui="http://v8.1c.ru/8.1/data/ui" '
        'xmlns:web="http://v8.1c.ru/8.1/data/ui/colors/web" '
        'xmlns:win="http://v8.1c.ru/8.1/data/ui/colors/windows" '
        'xmlns:xen="http://v8.1c.ru/8.3/xcf/enums" '
        'xmlns:xpr="http://v8.1c.ru/8.3/xcf/predef" '
        'xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" '
        'xmlns:xs="http://www.w3.org/2001/XMLSchema" '
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
        f'version="{fmt}">\n'
    )


def _insert_into_child_objects(text: str, fragment: str) -> str | None:
    """Вставка в ChildObjects самого объекта, не табличной части (последний закрывающий тег)."""
    last = text.rfind("</ChildObjects>")
    if last >= 0:
        return text[:last] + fragment + text[last:]
    closers = list(re.finditer(r"<ChildObjects\s*/>", text))
    if not closers:
        return None
    hit = closers[-1]
    return (
        text[: hit.start()]
        + "<ChildObjects>\n"
        + fragment
        + "\t\t</ChildObjects>"
        + text[hit.end() :]
    )


def _attribute_fragment(name: str, type_xml: str) -> str:
    return (
        f'\t\t\t<Attribute uuid="{uuid.uuid4()}">\n'
        "\t\t\t\t<Properties>\n"
        f"\t\t\t\t\t<Name>{name}</Name>\n"
        "\t\t\t\t\t<Synonym/>\n"
        "\t\t\t\t\t<Comment/>\n"
        f"\t\t\t\t\t{type_xml}\n"
        "\t\t\t\t\t<PasswordMode>false</PasswordMode>\n"
        "\t\t\t\t\t<Format/>\n"
        "\t\t\t\t\t<EditFormat/>\n"
        "\t\t\t\t\t<ToolTip/>\n"
        "\t\t\t\t\t<MarkNegatives>false</MarkNegatives>\n"
        "\t\t\t\t\t<Mask/>\n"
        "\t\t\t\t\t<MultiLine>false</MultiLine>\n"
        "\t\t\t\t\t<ExtendedEdit>false</ExtendedEdit>\n"
        '\t\t\t\t\t<MinValue xsi:nil="true"/>\n'
        '\t\t\t\t\t<MaxValue xsi:nil="true"/>\n'
        "\t\t\t\t\t<FillFromFillingValue>false</FillFromFillingValue>\n"
        '\t\t\t\t\t<FillValue xsi:nil="true"/>\n'
        "\t\t\t\t\t<FillChecking>DontCheck</FillChecking>\n"
        "\t\t\t\t\t<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>\n"
        "\t\t\t\t\t<ChoiceParameterLinks/>\n"
        "\t\t\t\t\t<ChoiceParameters/>\n"
        "\t\t\t\t\t<QuickChoice>Auto</QuickChoice>\n"
        "\t\t\t\t\t<CreateOnInput>Auto</CreateOnInput>\n"
        "\t\t\t\t\t<ChoiceForm/>\n"
        "\t\t\t\t\t<LinkByType/>\n"
        "\t\t\t\t\t<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>\n"
        "\t\t\t\t\t<Indexing>DontIndex</Indexing>\n"
        "\t\t\t\t\t<FullTextSearch>DontUse</FullTextSearch>\n"
        "\t\t\t\t\t<DataHistory>Use</DataHistory>\n"
        "\t\t\t\t</Properties>\n"
        "\t\t\t</Attribute>\n"
    )


def _metadata_declares_field(obj_text: str, field: str) -> bool:
    esc = re.escape(field)
    if re.search(rf'<xr:StandardAttribute name="{esc}"', obj_text):
        return True
    return bool(
        re.search(
            rf"<(?:Attribute|AddressingAttribute|Column|Dimension|Resource)\b[^>]*>\s*<Properties>\s*<Name>{esc}</Name>",
            obj_text,
        )
    )


def _standard_list_field_available(obj_text: str, tag: str, field: str) -> bool:
    eng = _QUERY_ALIAS_TO_STANDARD_ATTR.get(field, field)
    if eng in {"Ref", "DeletionMark"} or field in {"Ссылка", "ПометкаУдаления"}:
        return True
    if tag in {"Document", "BusinessProcess", "Task", "DocumentJournal"} and eng in {"Date", "Number"}:
        return True
    if tag in {"Document", "DocumentJournal"} and eng == "Posted":
        return True
    if tag == "DocumentJournal" and (eng == "Type" or field in {"Тип", "Type"}):
        return True
    if tag == "Task" and eng in {"Executed", "Description", "BusinessProcess", "RoutePoint"}:
        return True
    if tag == "BusinessProcess" and eng in {"Started", "Completed", "HeadTask"}:
        return True
    if tag == "ChartOfCharacteristicTypes" and (
        eng == "ValueType" or field in {"ТипЗначения", "ValueType"}
    ):
        return True
    if tag in {"Catalog", "ChartOfCharacteristicTypes"}:
        if eng == "Description":
            m = re.search(r"<DescriptionLength>(\d+)</DescriptionLength>", obj_text)
            return bool(m and int(m.group(1)) > 0)
        if eng == "Code":
            m = re.search(r"<CodeLength>(\d+)</CodeLength>", obj_text)
            return bool(m and int(m.group(1)) > 0)
        if eng in {"Parent", "IsFolder"}:
            return "<Hierarchical>true</Hierarchical>" in obj_text
        if eng in {"Predefined", "PredefinedDataName"}:
            return True
    return False


def _list_field_available(obj_text: str, tag: str, field: str) -> bool:
    head = field.split(".", 1)[0]
    if not head or head in _DYNAMIC_LIST_PLATFORM_FIELDS:
        return True
    header = re.sub(r"(?s)<TabularSection\b[^>]*>.*?</TabularSection>", "", obj_text)
    if _metadata_declares_field(header, head):
        return True
    if tag == "DocumentJournal" and head in _JOURNAL_ALWAYS_FIELDS:
        return True
    return _standard_list_field_available(obj_text, tag, head)


_RESERVED_SYNTH_FIELDS = frozenset(
    {
        "ТипЗначения",
        "ValueType",
        "Ссылка",
        "Ref",
        "Код",
        "Code",
        "Наименование",
        "Description",
        "Родитель",
        "Parent",
        "Владелец",
        "Owner",
        "ПометкаУдаления",
        "DeletionMark",
        "ЭтоГруппа",
        "IsFolder",
        "Предопределенный",
        "Predefined",
        "ИмяПредопределенныхДанных",
        "PredefinedDataName",
        "Номер",
        "Number",
        "Дата",
        "Date",
        "Проведен",
        "Posted",
        "ВедущаяЗадача",
        "HeadTask",
        "Стартован",
        "Started",
        "Завершен",
        "Completed",
        "Выполнена",
        "Executed",
        "БизнесПроцесс",
        "BusinessProcess",
        "ТочкаМаршрута",
        "RoutePoint",
    }
)


def _ensure_export_procedure(bsl_path: Path, proc_name: str) -> bool:
    if bsl_path.is_file():
        try:
            text = bsl_path.read_text(encoding="utf-8-sig")
        except OSError:
            return False
    else:
        text = ""
    if _RX_BSL_ROUTINE.search(text) and re.search(
        rf"(?im)^[ \t]*(?:Процедура|Функция|Procedure|Function)\s+{re.escape(proc_name)}\b",
        text,
    ):
        return False
    addition = f"\r\nПроцедура {proc_name}() Экспорт\r\nКонецПроцедуры\r\n"
    if not text.strip():
        text = "// Автозаглушка\r\n" + addition.lstrip("\r\n")
    else:
        text = text.rstrip() + addition
    _write_utf8_bom(bsl_path, text)
    return True


def _write_stub_common_module(dump_root: Path, name: str) -> None:
    fmt = detect_dump_format_version(dump_root)
    xml = (
        _meta_xmlns(fmt)
        + f'\t<CommonModule uuid="{uuid.uuid4()}">\n'
        + "\t\t<Properties>\n"
        + f"\t\t\t<Name>{name}</Name>\n"
        + "\t\t\t<Synonym/>\n"
        + "\t\t\t<Comment/>\n"
        + "\t\t\t<Global>false</Global>\n"
        + "\t\t\t<ClientManagedApplication>false</ClientManagedApplication>\n"
        + "\t\t\t<Server>true</Server>\n"
        + "\t\t\t<ExternalConnection>false</ExternalConnection>\n"
        + "\t\t\t<ClientOrdinaryApplication>false</ClientOrdinaryApplication>\n"
        + "\t\t\t<ServerCall>true</ServerCall>\n"
        + "\t\t\t<Privileged>false</Privileged>\n"
        + "\t\t\t<ReturnValuesReuse>DontUse</ReturnValuesReuse>\n"
        + "\t\t</Properties>\n"
        + "\t</CommonModule>\n"
        + "</MetaDataObject>\n"
    )
    _write_utf8_bom(dump_root / "CommonModules" / f"{name}.xml", xml)
    _ensure_child_in_configuration_xml(dump_root, "CommonModule", name)


def _ensure_module_is_server(xml_path: Path) -> bool:
    try:
        raw0 = xml_path.read_bytes()
        text = raw0.decode("utf-8-sig")
    except (OSError, UnicodeDecodeError):
        return False
    if "<Server>false</Server>" not in text:
        return False
    new_text = text.replace("<Server>false</Server>", "<Server>true</Server>", 1)
    _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
    return True


def _ensure_scheduled_job_module_methods(dump_root: Path) -> list[str]:
    """MethodName/Handler CommonModule.X.Proc — пустая экспортная процедура в модуле."""
    done: list[str] = []
    calls: set[tuple[str, str]] = set()
    for folder in ("ScheduledJobs", "EventSubscriptions"):
        base = dump_root / folder
        if not base.is_dir():
            continue
        for xml_path in base.glob("*.xml"):
            try:
                text = xml_path.read_text(encoding="utf-8-sig")
            except OSError:
                continue
            for _tag, mod_name, proc_name in _RX_COMMON_MODULE_CALL.findall(text):
                if _RX_MD_IDENTIFIER.match(mod_name) and _RX_MD_IDENTIFIER.match(proc_name):
                    calls.add((mod_name, proc_name))
    for mod_name, proc_name in sorted(calls):
        mod_xml = dump_root / "CommonModules" / f"{mod_name}.xml"
        if not mod_xml.is_file():
            _write_stub_common_module(dump_root, mod_name)
            done.append(f"модульМетода:CommonModules/{mod_name}.xml")
        else:
            bsl_existing = dump_root / "CommonModules" / mod_name / "Ext" / "Module.bsl"
            stubby = True
            if bsl_existing.is_file():
                try:
                    body = bsl_existing.read_text(encoding="utf-8-sig")
                except OSError:
                    body = ""
                stubby = (not body.strip()) or ("Автозаглушка" in body) or len(body) < 500
            if stubby and _ensure_module_is_server(mod_xml):
                done.append(f"серверМодуля:CommonModules/{mod_name}.xml")
        bsl = dump_root / "CommonModules" / mod_name / "Ext" / "Module.bsl"
        if _ensure_export_procedure(bsl, proc_name):
            done.append(f"процедура:{mod_name}.{proc_name}")
    return done


def _write_fragment_document(
    dump_root: Path,
    name: str,
    register_items: list[tuple[str, str]],
    *,
    posting_allow: bool,
    attribute_name: str = "",
    attribute_type_xml: str = "",
) -> None:
    fmt = detect_dump_format_version(dump_root)
    g = [str(uuid.uuid4()) for _ in range(11)]
    std = "".join(
        _std_attr_minimal(n, fmt) for n in ("Posted", "Ref", "DeletionMark", "Date", "Number")
    )
    records = "<RegisterRecords/>"
    if register_items:
        lines = [
            f'\t\t\t\t<xr:Item xsi:type="xr:MDObjectRef">{kind}.{reg}</xr:Item>'
            for kind, reg in register_items
        ]
        records = "<RegisterRecords>\n" + "\n".join(lines) + "\n\t\t\t</RegisterRecords>"
    posting = "Allow" if posting_allow or register_items else "Deny"
    child = "\t\t<ChildObjects/>"
    if attribute_name and attribute_type_xml:
        child = (
            "\t\t<ChildObjects>\n"
            + _attribute_fragment(attribute_name, attribute_type_xml)
            + "\t\t</ChildObjects>"
        )
    xml = (
        _meta_xmlns(fmt)
        + f'\t<Document uuid="{g[0]}">\n'
        + "\t\t<InternalInfo>\n"
        + f'\t\t\t<xr:GeneratedType name="DocumentObject.{name}" category="Object">\n'
        + f"\t\t\t\t<xr:TypeId>{g[1]}</xr:TypeId>\n"
        + f"\t\t\t\t<xr:ValueId>{g[2]}</xr:ValueId>\n"
        + "\t\t\t</xr:GeneratedType>\n"
        + f'\t\t\t<xr:GeneratedType name="DocumentRef.{name}" category="Ref">\n'
        + f"\t\t\t\t<xr:TypeId>{g[3]}</xr:TypeId>\n"
        + f"\t\t\t\t<xr:ValueId>{g[4]}</xr:ValueId>\n"
        + "\t\t\t</xr:GeneratedType>\n"
        + f'\t\t\t<xr:GeneratedType name="DocumentSelection.{name}" category="Selection">\n'
        + f"\t\t\t\t<xr:TypeId>{g[5]}</xr:TypeId>\n"
        + f"\t\t\t\t<xr:ValueId>{g[6]}</xr:ValueId>\n"
        + "\t\t\t</xr:GeneratedType>\n"
        + f'\t\t\t<xr:GeneratedType name="DocumentList.{name}" category="List">\n'
        + f"\t\t\t\t<xr:TypeId>{g[7]}</xr:TypeId>\n"
        + f"\t\t\t\t<xr:ValueId>{g[8]}</xr:ValueId>\n"
        + "\t\t\t</xr:GeneratedType>\n"
        + f'\t\t\t<xr:GeneratedType name="DocumentManager.{name}" category="Manager">\n'
        + f"\t\t\t\t<xr:TypeId>{g[9]}</xr:TypeId>\n"
        + f"\t\t\t\t<xr:ValueId>{g[10]}</xr:ValueId>\n"
        + "\t\t\t</xr:GeneratedType>\n"
        + "\t\t</InternalInfo>\n"
        + "\t\t<Properties>\n"
        + f"\t\t\t<Name>{name}</Name>\n"
        + "\t\t\t<Synonym/>\n"
        + "\t\t\t<Comment/>\n"
        + "\t\t\t<UseStandardCommands>true</UseStandardCommands>\n"
        + "\t\t\t<Numerator/>\n"
        + "\t\t\t<NumberType>String</NumberType>\n"
        + "\t\t\t<NumberLength>9</NumberLength>\n"
        + "\t\t\t<NumberAllowedLength>Variable</NumberAllowedLength>\n"
        + "\t\t\t<NumberPeriodicity>Nonperiodical</NumberPeriodicity>\n"
        + "\t\t\t<CheckUnique>true</CheckUnique>\n"
        + "\t\t\t<Autonumbering>true</Autonumbering>\n"
        + "\t\t\t<StandardAttributes>\n"
        + std
        + "\t\t\t</StandardAttributes>\n"
        + "\t\t\t<Characteristics/>\n"
        + "\t\t\t<BasedOn/>\n"
        + "\t\t\t<InputByString>\n"
        + f"\t\t\t\t<xr:Field>Document.{name}.StandardAttribute.Number</xr:Field>\n"
        + "\t\t\t</InputByString>\n"
        + "\t\t\t<CreateOnInput>Use</CreateOnInput>\n"
        + "\t\t\t<SearchStringModeOnInputByString>Begin</SearchStringModeOnInputByString>\n"
        + "\t\t\t<FullTextSearchOnInputByString>DontUse</FullTextSearchOnInputByString>\n"
        + "\t\t\t<ChoiceDataGetModeOnInputByString>Directly</ChoiceDataGetModeOnInputByString>\n"
        + "\t\t\t<DefaultObjectForm/>\n"
        + "\t\t\t<DefaultListForm/>\n"
        + "\t\t\t<DefaultChoiceForm/>\n"
        + "\t\t\t<AuxiliaryObjectForm/>\n"
        + "\t\t\t<AuxiliaryListForm/>\n"
        + "\t\t\t<AuxiliaryChoiceForm/>\n"
        + f"\t\t\t<Posting>{posting}</Posting>\n"
        + f"\t\t\t<RealTimePosting>{posting}</RealTimePosting>\n"
        + "\t\t\t<RegisterRecordsDeletion>AutoDeleteOnUnpost</RegisterRecordsDeletion>\n"
        + "\t\t\t<RegisterRecordsWritingOnPost>WriteSelected</RegisterRecordsWritingOnPost>\n"
        + "\t\t\t<SequenceFilling>AutoFillOff</SequenceFilling>\n"
        + f"\t\t\t{records}\n"
        + "\t\t\t<PostInPrivilegedMode>true</PostInPrivilegedMode>\n"
        + "\t\t\t<UnpostInPrivilegedMode>true</UnpostInPrivilegedMode>\n"
        + "\t\t\t<IncludeHelpInContents>false</IncludeHelpInContents>\n"
        + "\t\t\t<DataLockFields/>\n"
        + "\t\t\t<DataLockControlMode>Managed</DataLockControlMode>\n"
        + "\t\t\t<FullTextSearch>Use</FullTextSearch>\n"
        + "\t\t\t<ObjectPresentation/>\n"
        + "\t\t\t<ExtendedObjectPresentation/>\n"
        + "\t\t\t<ListPresentation/>\n"
        + "\t\t\t<ExtendedListPresentation/>\n"
        + "\t\t\t<Explanation/>\n"
        + "\t\t\t<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>\n"
        + "\t\t\t<DataHistory>DontUse</DataHistory>\n"
        + "\t\t\t<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>\n"
        + "\t\t\t<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>\n"
        + "\t\t</Properties>\n"
        + child
        + "\n\t</Document>\n</MetaDataObject>\n"
    )
    _write_utf8_bom(dump_root / "Documents" / f"{name}.xml", xml)
    _ensure_child_in_configuration_xml(dump_root, "Document", name)


def _missing_recorder_registers(dump_root: Path, used: set[tuple[str, str]]) -> list[tuple[str, str]]:
    missing: list[tuple[str, str]] = []
    for folder, kind in (
        ("AccumulationRegisters", "AccumulationRegister"),
        ("AccountingRegisters", "AccountingRegister"),
        ("CalculationRegisters", "CalculationRegister"),
    ):
        base = dump_root / folder
        if not base.is_dir():
            continue
        for xml_path in sorted(base.glob("*.xml")):
            key = (kind, xml_path.stem)
            if key not in used:
                missing.append(key)
    return missing


def _ensure_string_attribute(xml_path: Path, attr_name: str, type_xml: str) -> bool:
    try:
        raw0 = xml_path.read_bytes()
        text = raw0.decode("utf-8-sig")
    except (OSError, UnicodeDecodeError):
        return False
    if _metadata_declares_field(text, attr_name):
        return False
    new_text = _insert_into_child_objects(text, _attribute_fragment(attr_name, type_xml))
    if not new_text or new_text == text:
        return False
    _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
    return True


def _criterion_type_xml(text: str) -> str:
    m = re.search(r"<Type>.*?</Type>", text, re.DOTALL)
    if m and "<v8:Type>" in m.group(0):
        return m.group(0)
    return "<Type><v8:Type>xs:string</v8:Type></Type>"


def _filter_content_target_exists(dump_root: Path, ref: str) -> bool:
    parts = ref.strip().split(".")
    if len(parts) < 4:
        return False
    tag, obj_name, kind = parts[0], parts[1], parts[2]
    folder = MD_TAG_TO_FOLDER.get(tag)
    if not folder:
        return False
    path = dump_root / folder / f"{obj_name}.xml"
    if not path.is_file():
        return False
    try:
        text = path.read_text(encoding="utf-8-sig")
    except OSError:
        return False
    if kind == "Attribute" and len(parts) >= 4:
        return _metadata_declares_field(text, parts[3])
    if kind == "TabularSection" and len(parts) >= 6 and parts[4] == "Attribute":
        ts_name, attr_name = parts[3], parts[5]
        for block in re.findall(r"<TabularSection\b[^>]*>.*?</TabularSection>", text, re.DOTALL):
            if re.search(rf"<Name>{re.escape(ts_name)}</Name>", block) and re.search(
                rf"<Name>{re.escape(attr_name)}</Name>", block
            ):
                return True
        return False
    return False


def _repair_filter_criterion_content(dump_root: Path) -> list[str]:
    done: list[str] = []
    base = dump_root / "FilterCriteria"
    if not base.is_dir():
        return done
    for xml_path in base.glob("*.xml"):
        try:
            raw0 = xml_path.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        content_m = re.search(r"<Content\b[^>]*>(.*?)</Content>|<Content\s*/>", text, re.DOTALL)
        if content_m is None:
            continue
        inner = content_m.group(1) or ""

        def _keep_item(match: re.Match[str]) -> str:
            if _filter_content_target_exists(dump_root, match.group(1)):
                return match.group(0)
            return ""

        new_inner = re.sub(
            r"[ \t]*<xr:Item[^>]*>\s*([^<]+)\s*</xr:Item>\s*\r?\n?",
            _keep_item,
            inner,
        )
        if re.search(r"<xr:Item\b", new_inner):
            if new_inner != inner:
                new_text = text[: content_m.start()] + "<Content>" + new_inner + "</Content>" + text[content_m.end() :]
                if content_m.group(0).endswith("/>"):
                    new_text = text
                _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
                done.append(f"составОтбора:{xml_path.name}")
            continue
        host = _first_document_name_in_dump(dump_root) or _FILTER_CONTENT_DOCUMENT
        host_path = dump_root / "Documents" / f"{host}.xml"
        type_xml = _criterion_type_xml(text)
        if not host_path.is_file():
            _write_fragment_document(
                dump_root,
                host,
                [],
                posting_allow=False,
                attribute_name=_FILTER_CONTENT_ATTRIBUTE,
                attribute_type_xml=type_xml,
            )
        else:
            _ensure_string_attribute(host_path, _FILTER_CONTENT_ATTRIBUTE, type_xml)
        item = (
            "\n\t\t\t\t<xr:Item xsi:type=\"xr:MDObjectRef\">"
            f"Document.{host}.Attribute.{_FILTER_CONTENT_ATTRIBUTE}</xr:Item>\n\t\t\t"
        )
        new_text = (
            text[: content_m.start()]
            + "<Content>"
            + item
            + "</Content>"
            + text[content_m.end() :]
        )
        _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
        done.append(f"составОтбора:{xml_path.name}->{host}")
    return done


def _minimal_common_form_xml(dump_root: Path, name: str) -> str:
    fmt = detect_dump_format_version(dump_root)
    return (
        _meta_xmlns(fmt)
        + f'\t<CommonForm uuid="{uuid.uuid4()}">\n'
        + "\t\t<Properties>\n"
        + f"\t\t\t<Name>{name}</Name>\n"
        + "\t\t\t<Synonym/>\n"
        + "\t\t\t<Comment/>\n"
        + "\t\t\t<FormType>Managed</FormType>\n"
        + "\t\t\t<IncludeHelpInContents>false</IncludeHelpInContents>\n"
        + "\t\t\t<UsePurposes>\n"
        + '\t\t\t\t<v8:Value xsi:type="app:ApplicationUsePurpose">PlatformApplication</v8:Value>\n'
        + "\t\t\t</UsePurposes>\n"
        + "\t\t\t<UseStandardCommands>false</UseStandardCommands>\n"
        + "\t\t\t<ExtendedPresentation/>\n"
        + "\t\t\t<Explanation/>\n"
        + "\t\t</Properties>\n"
        + "\t</CommonForm>\n"
        + "</MetaDataObject>\n"
    )


def _minimal_managed_form_xml(fmt: str, report_form_type: str) -> str:
    report_bits = ""
    if report_form_type:
        report_bits = f"\t<ReportFormType>{report_form_type}</ReportFormType>\n"
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<Form xmlns="http://v8.1c.ru/8.3/xcf/logform" '
        'xmlns:app="http://v8.1c.ru/8.2/managed-application/core" '
        'xmlns:cfg="http://v8.1c.ru/8.1/data/enterprise/current-config" '
        'xmlns:dcscor="http://v8.1c.ru/8.1/data-composition-system/core" '
        'xmlns:dcssch="http://v8.1c.ru/8.1/data-composition-system/schema" '
        'xmlns:dcsset="http://v8.1c.ru/8.1/data-composition-system/settings" '
        'xmlns:ent="http://v8.1c.ru/8.1/data/enterprise" '
        'xmlns:lf="http://v8.1c.ru/8.2/managed-application/logform" '
        'xmlns:pal="http://v8.1c.ru/8.1/data/ui/colors/palette" '
        'xmlns:style="http://v8.1c.ru/8.1/data/ui/style" '
        'xmlns:sys="http://v8.1c.ru/8.1/data/ui/fonts/system" '
        'xmlns:v8="http://v8.1c.ru/8.1/data/core" '
        'xmlns:v8ui="http://v8.1c.ru/8.1/data/ui" '
        'xmlns:web="http://v8.1c.ru/8.1/data/ui/colors/web" '
        'xmlns:win="http://v8.1c.ru/8.1/data/ui/colors/windows" '
        'xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" '
        'xmlns:xs="http://www.w3.org/2001/XMLSchema" '
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
        f'version="{fmt}">\n'
        + report_bits
        + '\t<AutoCommandBar name="" id="-1"/>\n'
        + "\t<Attributes/>\n"
        + "</Form>\n"
    )


def _ensure_referenced_report_common_forms(dump_root: Path) -> list[str]:
    done: list[str] = []
    wanted: dict[str, str] = {}
    for xml_path in dump_root.rglob("*.xml"):
        if xml_path.name.lower() in {"configuration.xml", "configdumpinfo.xml"}:
            continue
        try:
            text = xml_path.read_text(encoding="utf-8-sig")
        except OSError:
            continue
        if "CommonForm." not in text:
            continue
        for prop, form_name in _RX_COMMON_FORM_PROP.findall(text):
            kind = _REPORT_FORM_TYPE_BY_PROP.get(prop, "")
            prev = wanted.get(form_name)
            if prev is None or (prev != "Main" and kind == "Main"):
                wanted[form_name] = kind
    if not wanted:
        return done
    fmt = detect_dump_format_version(dump_root)
    for form_name, report_kind in sorted(wanted.items()):
        xml_path = dump_root / "CommonForms" / f"{form_name}.xml"
        form_xml = dump_root / "CommonForms" / form_name / "Ext" / "Form.xml"
        if not xml_path.is_file():
            _write_utf8_bom(xml_path, _minimal_common_form_xml(dump_root, form_name))
            _ensure_child_in_configuration_xml(dump_root, "CommonForm", form_name)
            done.append(f"общаяФорма:{form_name}")
        if not form_xml.is_file():
            _write_utf8_bom(form_xml, _minimal_managed_form_xml(fmt, report_kind))
            done.append(f"общаяФормаФайл:{form_name}")
    return done


def _dynamic_list_bindings(form_text: str) -> list[tuple[str, str, str]]:
    found: list[tuple[str, str, str]] = []
    for m in _RX_DYNAMIC_LIST_ATTR.finditer(form_text):
        pair = _pair_from_md_object_ref(m.group(2).strip())
        if pair:
            found.append((m.group(1), pair[0], pair[1]))
    return found


_QUERY_RU_FOLDERS: tuple[tuple[str, str], ...] = (
    ("РегистрСведений", "InformationRegisters"),
    ("РегистрНакопления", "AccumulationRegisters"),
    ("РегистрБухгалтерии", "AccountingRegisters"),
    ("РегистрРасчета", "CalculationRegisters"),
    ("ПланВидовХарактеристик", "ChartsOfCharacteristicTypes"),
    ("ПланВидовРасчета", "ChartsOfCalculationTypes"),
    ("ПланСчетов", "ChartsOfAccounts"),
    ("ЖурналДокументов", "DocumentJournals"),
    ("БизнесПроцесс", "BusinessProcesses"),
    ("Справочник", "Catalogs"),
    ("Документ", "Documents"),
    ("Перечисление", "Enums"),
    ("Константа", "Constants"),
    ("Задача", "Tasks"),
)

_RELAX_LIST_SPECS: tuple[tuple[str, str], ...] = (
    ("DocumentJournals", "DocumentJournal"),
    ("Documents", "Document"),
    ("Catalogs", "Catalog"),
    ("BusinessProcesses", "BusinessProcess"),
    ("Tasks", "Task"),
    ("ChartsOfCharacteristicTypes", "ChartOfCharacteristicTypes"),
)


def _query_text_unusable(dump_root: Path, obj_text: str, tag: str, query: str) -> bool:
    for ru, folder in _QUERY_RU_FOLDERS:
        for name in re.findall(rf"(?<![\w.]){ru}\.([А-Яа-яЁёA-Za-z0-9_]+)", query):
            if not (dump_root / folder / f"{name}.xml").is_file():
                return True
    for fm in re.finditer(r"\.([А-Яа-яЁёA-Za-z_][А-Яа-яЁёA-Za-z0-9_]*)", query):
        if not _list_field_available(obj_text, tag, fm.group(1)):
            return True
    return False


def _relax_dynamic_list_forms(dump_root: Path) -> list[str]:
    """Снимает ручной запрос и Список.*, если поля нет ни в метаданных, ни в живом запросе."""
    done: list[str] = []
    for folder, tag in _RELAX_LIST_SPECS:
        base = dump_root / folder
        if not base.is_dir():
            continue
        for obj_xml in base.glob("*.xml"):
            try:
                obj_text = obj_xml.read_text(encoding="utf-8-sig")
            except OSError:
                continue
            obj_name = obj_xml.stem
            forms_root = base / obj_name / "Forms"
            if not forms_root.is_dir():
                continue
            for form_xml in forms_root.rglob("Form.xml"):
                try:
                    raw0 = form_xml.read_bytes()
                    text = raw0.decode("utf-8-sig")
                except (OSError, UnicodeDecodeError):
                    continue
                bindings = [
                    (list_name, btag, obj)
                    for list_name, btag, obj in _dynamic_list_bindings(text)
                    if btag == tag and obj == obj_name
                ]
                if not bindings and f"{tag}.{obj_name}" not in text:
                    continue
                list_names = {b[0] for b in bindings} or {"Список"}
                kept_aliases: set[str] = set()

                def _settings_repl(match: re.Match[str]) -> str:
                    block = match.group(0)
                    if f"{tag}.{obj_name}" not in block:
                        return block
                    qt = re.search(r"<QueryText>(.*?)</QueryText>", block, re.DOTALL)
                    if not qt:
                        return block
                    query = qt.group(1)
                    if _query_text_unusable(dump_root, obj_text, tag, query):
                        block = block.replace(
                            "<ManualQuery>true</ManualQuery>",
                            "<ManualQuery>false</ManualQuery>",
                        )
                        return re.sub(
                            r"<QueryText>.*?</QueryText>",
                            "<QueryText/>",
                            block,
                            flags=re.DOTALL,
                        )
                    kept_aliases.update(
                        re.findall(
                            r"(?i)\bКАК\s+([А-Яа-яЁёA-Za-z_][А-Яа-яЁёA-Za-z0-9_]*)",
                            query,
                        )
                    )
                    return block

                new_text = re.sub(
                    r"<Settings\b[^>]*>.*?</Settings>",
                    _settings_repl,
                    text,
                    flags=re.DOTALL,
                )

                def _field_ok(field: str) -> bool:
                    head = field.split(".", 1)[0]
                    if head in kept_aliases:
                        return True
                    return _list_field_available(obj_text, tag, head)

                def _bound_field(path: str) -> str | None:
                    for list_name in list_names:
                        prefix = list_name + "."
                        if path.startswith(prefix):
                            return path[len(prefix) :]
                        current = f"Items.{list_name}.CurrentData."
                        if path.startswith(current):
                            return path[len(current) :]
                    return None

                def _control_repl(match: re.Match[str]) -> str:
                    block = match.group(0)
                    dp = _RX_FORM_DATA_PATH.search(block)
                    if not dp:
                        return block
                    field = _bound_field(dp.group(1).strip())
                    if field is not None and not _field_ok(field):
                        return ""
                    return block

                new_text = _RX_FORM_CONTROL_WITH_DATAPATH.sub(_control_repl, new_text)

                def _use_always_repl(match: re.Match[str]) -> str:
                    field = _bound_field(match.group(1).strip())
                    if field is not None and not _field_ok(field):
                        return ""
                    return match.group(0)

                new_text = re.sub(
                    r"[ \t]*<Field>([^<]+)</Field>\s*\r?\n?",
                    _use_always_repl,
                    new_text,
                )

                def _rowpic_repl(match: re.Match[str]) -> str:
                    field = _bound_field(match.group(1).strip())
                    if field is not None and not _field_ok(field):
                        return ""
                    return match.group(0)

                new_text = re.sub(
                    r"[ \t]*<RowPictureDataPath>([^<]+)</RowPictureDataPath>\s*\r?\n?",
                    _rowpic_repl,
                    new_text,
                )
                if new_text != text:
                    _write_dump_xml_preserving_bom(form_xml, new_text, raw0)
                    done.append(f"поляСписка:{form_xml.relative_to(dump_root).as_posix()}")
    return done


def _clean_stripped_journal_list_forms(dump_root: Path) -> list[str]:
    return _relax_dynamic_list_forms(dump_root)


def _synthesize_dynamic_list_object_fields(dump_root: Path) -> list[str]:
    """Недостающие поля списка БП/задачи/ПВХ — реквизит xs:string."""
    done: list[str] = []
    needed: dict[tuple[str, str], set[str]] = {}
    for form_xml in dump_root.rglob("Form.xml"):
        try:
            text = form_xml.read_text(encoding="utf-8-sig")
        except OSError:
            continue
        bindings = _dynamic_list_bindings(text)
        if not bindings:
            continue
        for list_name, tag, obj_name in bindings:
            if tag not in _DL_SYNTH_FOLDERS:
                continue
            folder = _DL_SYNTH_FOLDERS[tag]
            obj_path = dump_root / folder / f"{obj_name}.xml"
            if not obj_path.is_file():
                continue
            try:
                obj_text = obj_path.read_text(encoding="utf-8-sig")
            except OSError:
                continue
            for dp in _RX_FORM_DATA_PATH.findall(text):
                path = dp.strip()
                prefix = list_name + "."
                if not path.startswith(prefix):
                    continue
                field = path[len(prefix) :].split(".", 1)[0]
                if not field or not _RX_MD_IDENTIFIER.match(field):
                    continue
                if field in _RESERVED_SYNTH_FIELDS:
                    continue
                if _list_field_available(obj_text, tag, field):
                    continue
                needed.setdefault((tag, obj_name), set()).add(field)
    type_xml = "<Type><v8:Type>xs:string</v8:Type></Type>"
    for (tag, obj_name), fields in sorted(needed.items()):
        folder = _DL_SYNTH_FOLDERS[tag]
        obj_path = dump_root / folder / f"{obj_name}.xml"
        for field in sorted(fields):
            if _ensure_string_attribute(obj_path, field, type_xml):
                done.append(f"полеСписка:{tag}.{obj_name}.{field}")
    return done


def _http_root_token(name: str, used: set[str]) -> str:
    base = "stub-" + re.sub(r"[^0-9A-Za-z_]", "", name)
    if len(base) <= 5:
        base = "stub-" + uuid.uuid4().hex[:8]
    token = base
    n = 2
    while token.lower() in used:
        token = f"{base}{n}"
        n += 1
    used.add(token.lower())
    return token


def _uniquify_http_service_root_urls(dump_root: Path) -> list[str]:
    folder = dump_root / "HTTPServices"
    if not folder.is_dir():
        return []
    rows: list[tuple[Path, bytes, str, str]] = []
    for xml_path in sorted(folder.glob("*.xml")):
        try:
            raw0 = xml_path.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        m = re.search(r"<RootURL>([^<]*)</RootURL>", text)
        rows.append((xml_path, raw0, text, (m.group(1).strip() if m else "")))
    counts: dict[str, int] = {}
    for _p, _r, _t, url in rows:
        if url:
            counts[url.lower()] = counts.get(url.lower(), 0) + 1
    used: set[str] = set()
    done: list[str] = []
    for xml_path, raw0, text, url in rows:
        clash = (not url) or url.lower() == "stub" or counts.get(url.lower(), 0) > 1 or url.lower() in used
        if not clash:
            used.add(url.lower())
            continue
        token = _http_root_token(xml_path.stem, used)
        if re.search(r"<RootURL>[^<]*</RootURL>", text):
            new_text = re.sub(r"<RootURL>[^<]*</RootURL>", f"<RootURL>{token}</RootURL>", text, count=1)
        else:
            new_text = text.replace("</Properties>", f"<RootURL>{token}</RootURL>\n\t\t\t</Properties>", 1)
        if new_text != text:
            _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
            done.append(f"rootURL:{xml_path.name}->{token}")
    return done


_DOC_NESTED_UNIVERSAL = frozenset(
    {
        "Ссылка",
        "Ref",
        "Номер",
        "Number",
        "Дата",
        "Date",
        "Проведен",
        "Posted",
        "ПометкаУдаления",
        "DeletionMark",
    }
)


def _strip_nested_document_datapaths(dump_root: Path) -> list[str]:
    """Убирает Дерево.Документ.Реквизит, если это не стандартное поле документа."""
    done: list[str] = []
    for form_xml in dump_root.rglob("Form.xml"):
        try:
            raw0 = form_xml.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        if ".Документ." not in text:
            continue

        def _ctrl(match: re.Match[str]) -> str:
            block = match.group(0)
            for dp in _RX_FORM_DATA_PATH.findall(block):
                tail = re.search(
                    r"\.Документ\.([А-Яа-яЁёA-Za-z_][А-Яа-яЁёA-Za-z0-9_]*)$",
                    dp.strip(),
                )
                if tail and tail.group(1) not in _DOC_NESTED_UNIVERSAL:
                    return ""
            return block

        new_text = _RX_FORM_CONTROL_WITH_DATAPATH.sub(_ctrl, text)
        if new_text != text:
            _write_dump_xml_preserving_bom(form_xml, new_text, raw0)
            done.append(f"путьДокумента:{form_xml.relative_to(dump_root).as_posix()}")
    return done


_DEEP_PATH_KEEP = frozenset(
    {
        "Ref",
        "Ссылка",
        "Code",
        "Код",
        "Description",
        "Наименование",
        "DeletionMark",
        "ПометкаУдаления",
        "Number",
        "Номер",
        "Date",
        "Дата",
    }
)


def _strip_deep_reference_datapaths(dump_root: Path) -> list[str]:
    """Убирает Объект.ТЧ.Реквизит.ПолеСсылки, если это не стандартное поле ссылки."""
    done: list[str] = []
    for form_xml in dump_root.rglob("Form.xml"):
        try:
            raw0 = form_xml.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        if text.count(".") < 3:
            continue

        def _ctrl(match: re.Match[str]) -> str:
            block = match.group(0)
            for dp in _RX_FORM_DATA_PATH.findall(block):
                parts = dp.strip().split(".")
                if len(parts) >= 4 and parts[0] != "Items" and parts[-1] not in _DEEP_PATH_KEEP:
                    return ""
            return block

        new_text = _RX_FORM_CONTROL_WITH_DATAPATH.sub(_ctrl, text)
        if new_text != text:
            _write_dump_xml_preserving_bom(form_xml, new_text, raw0)
            done.append(f"глубокийПуть:{form_xml.relative_to(dump_root).as_posix()}")
    return done


def _write_minimal_chart_of_characteristic_types(dump_root: Path, name: str) -> None:
    fmt = detect_dump_format_version(dump_root)
    g = [str(uuid.uuid4()) for _ in range(13)]
    cats = (
        ("ChartOfCharacteristicTypesObject", "Object"),
        ("ChartOfCharacteristicTypesRef", "Ref"),
        ("ChartOfCharacteristicTypesSelection", "Selection"),
        ("ChartOfCharacteristicTypesList", "List"),
        ("Characteristic", "Characteristic"),
        ("ChartOfCharacteristicTypesManager", "Manager"),
    )
    internal = "".join(
        f'\t\t\t<xr:GeneratedType name="{pref}.{name}" category="{cat}">\n'
        f"\t\t\t\t<xr:TypeId>{g[i * 2]}</xr:TypeId>\n"
        f"\t\t\t\t<xr:ValueId>{g[i * 2 + 1]}</xr:ValueId>\n"
        "\t\t\t</xr:GeneratedType>\n"
        for i, (pref, cat) in enumerate(cats)
    )
    std = "".join(
        _std_attr_minimal(n, fmt)
        for n in (
            "PredefinedDataName",
            "ValueType",
            "Description",
            "Code",
            "IsFolder",
            "Parent",
            "Predefined",
            "DeletionMark",
            "Ref",
        )
    )
    xml = (
        _meta_xmlns(fmt)
        + f'\t<ChartOfCharacteristicTypes uuid="{g[12]}">\n'
        + "\t\t<InternalInfo>\n"
        + internal
        + "\t\t</InternalInfo>\n"
        + "\t\t<Properties>\n"
        + f"\t\t\t<Name>{name}</Name>\n"
        + "\t\t\t<Synonym/>\n"
        + "\t\t\t<Comment/>\n"
        + "\t\t\t<UseStandardCommands>false</UseStandardCommands>\n"
        + "\t\t\t<IncludeHelpInContents>false</IncludeHelpInContents>\n"
        + "\t\t\t<CharacteristicExtValues/>\n"
        + "\t\t\t<Type>\n"
        + "\t\t\t\t<v8:Type>xs:string</v8:Type>\n"
        + "\t\t\t\t<v8:StringQualifiers>\n"
        + "\t\t\t\t\t<v8:Length>150</v8:Length>\n"
        + "\t\t\t\t\t<v8:AllowedLength>Variable</v8:AllowedLength>\n"
        + "\t\t\t\t</v8:StringQualifiers>\n"
        + "\t\t\t</Type>\n"
        + "\t\t\t<Hierarchical>false</Hierarchical>\n"
        + "\t\t\t<FoldersOnTop>true</FoldersOnTop>\n"
        + "\t\t\t<CodeLength>9</CodeLength>\n"
        + "\t\t\t<CodeAllowedLength>Variable</CodeAllowedLength>\n"
        + "\t\t\t<DescriptionLength>150</DescriptionLength>\n"
        + "\t\t\t<CodeSeries>WholeCharacteristicKind</CodeSeries>\n"
        + "\t\t\t<CheckUnique>false</CheckUnique>\n"
        + "\t\t\t<Autonumbering>false</Autonumbering>\n"
        + "\t\t\t<DefaultPresentation>AsDescription</DefaultPresentation>\n"
        + "\t\t\t<StandardAttributes>\n"
        + std
        + "\t\t\t</StandardAttributes>\n"
        + "\t\t\t<Characteristics/>\n"
        + "\t\t\t<PredefinedDataUpdate>Auto</PredefinedDataUpdate>\n"
        + "\t\t\t<EditType>InList</EditType>\n"
        + "\t\t\t<QuickChoice>false</QuickChoice>\n"
        + "\t\t\t<ChoiceMode>BothWays</ChoiceMode>\n"
        + "\t\t\t<InputByString/>\n"
        + "\t\t\t<CreateOnInput>DontUse</CreateOnInput>\n"
        + "\t\t\t<SearchStringModeOnInputByString>Begin</SearchStringModeOnInputByString>\n"
        + "\t\t\t<ChoiceDataGetModeOnInputByString>Directly</ChoiceDataGetModeOnInputByString>\n"
        + "\t\t\t<FullTextSearchOnInputByString>DontUse</FullTextSearchOnInputByString>\n"
        + "\t\t\t<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>\n"
        + "\t\t\t<DefaultObjectForm/>\n"
        + "\t\t\t<DefaultFolderForm/>\n"
        + "\t\t\t<DefaultListForm/>\n"
        + "\t\t\t<DefaultChoiceForm/>\n"
        + "\t\t\t<DefaultFolderChoiceForm/>\n"
        + "\t\t\t<AuxiliaryObjectForm/>\n"
        + "\t\t\t<AuxiliaryFolderForm/>\n"
        + "\t\t\t<AuxiliaryListForm/>\n"
        + "\t\t\t<AuxiliaryChoiceForm/>\n"
        + "\t\t\t<AuxiliaryFolderChoiceForm/>\n"
        + "\t\t\t<BasedOn/>\n"
        + "\t\t\t<DataLockFields/>\n"
        + "\t\t\t<DataLockControlMode>Automatic</DataLockControlMode>\n"
        + "\t\t\t<FullTextSearch>DontUse</FullTextSearch>\n"
        + "\t\t\t<ObjectPresentation/>\n"
        + "\t\t\t<ExtendedObjectPresentation/>\n"
        + "\t\t\t<ListPresentation/>\n"
        + "\t\t\t<ExtendedListPresentation/>\n"
        + "\t\t\t<Explanation/>\n"
        + "\t\t\t<DataHistory>DontUse</DataHistory>\n"
        + "\t\t\t<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>\n"
        + "\t\t\t<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>\n"
        + "\t\t</Properties>\n"
        + "\t\t<ChildObjects/>\n"
        + "\t</ChartOfCharacteristicTypes>\n"
        + "</MetaDataObject>\n"
    )
    folder = dump_root / "ChartsOfCharacteristicTypes"
    folder.mkdir(parents=True, exist_ok=True)
    _write_utf8_bom(folder / f"{name}.xml", xml)
    _ensure_child_in_configuration_xml(dump_root, "ChartOfCharacteristicTypes", name)


def _ensure_ext_dimension_characteristic_plans(dump_root: Path) -> list[str]:
    """План счетов с субконто требует существующий план видов характеристик."""
    done: list[str] = []
    coa = dump_root / "ChartsOfAccounts"
    if not coa.is_dir():
        return done
    names: set[str] = set()
    for xml_path in coa.glob("*.xml"):
        try:
            text = xml_path.read_text(encoding="utf-8-sig")
        except OSError:
            continue
        names.update(
            re.findall(
                r"<ExtDimensionTypes>\s*ChartOfCharacteristicTypes\.([А-Яа-яЁёA-Za-z0-9_]+)\s*</ExtDimensionTypes>",
                text,
            )
        )
    for name in sorted(names):
        if (dump_root / "ChartsOfCharacteristicTypes" / f"{name}.xml").is_file():
            continue
        if not _RX_MD_IDENTIFIER.match(name):
            continue
        _write_minimal_chart_of_characteristic_types(dump_root, name)
        done.append(f"субконтоПВХ:{name}")
    return done


def _dotted_metadata_ref_exists(dump_root: Path, ref: str) -> bool:
    parts = [p for p in ref.strip().split(".") if p]
    if len(parts) < 2:
        return True
    folder = MD_TAG_TO_FOLDER.get(parts[0])
    if folder is None:
        return True
    path = dump_root / folder / f"{parts[1]}.xml"
    if not path.is_file():
        return False
    if len(parts) < 4 or parts[2] == "StandardAttribute":
        return True
    try:
        text = path.read_text(encoding="utf-8-sig")
    except OSError:
        return False
    if parts[2] == "TabularSection":
        blocks = re.findall(r"(?s)<TabularSection\b[^>]*>.*?</TabularSection>", text)
        block = next(
            (b for b in blocks if re.search(rf"<Name>{re.escape(parts[3])}</Name>", b)),
            None,
        )
        if block is None:
            return False
        if len(parts) >= 6 and parts[4] == "Attribute":
            return bool(re.search(rf"<Name>{re.escape(parts[5])}</Name>", block))
        return True
    if parts[2] == "Attribute":
        return _metadata_declares_field(text, parts[3])
    return True


_RX_DOTTED_MD_REF = re.compile(
    r"(?:"
    + "|".join(sorted(MD_TAG_TO_FOLDER, key=len, reverse=True))
    + r")(?:\.[А-Яа-яЁёA-Za-z0-9_]+)+"
)
_RX_CHARACTERISTIC_BLOCK = re.compile(
    r"[ \t]*<xr:Characteristic>.*?</xr:Characteristic>\s*\r?\n?",
    re.DOTALL,
)


def _strip_broken_characteristics(dump_root: Path) -> list[str]:
    """Снимает характеристики, которые ссылаются на отсутствующую табличную часть или объект."""
    done: list[str] = []
    for xml_path in dump_root.rglob("*.xml"):
        if xml_path.name.lower() in {"configuration.xml", "configdumpinfo.xml"}:
            continue
        try:
            raw0 = xml_path.read_bytes()
        except OSError:
            continue
        if b"<xr:Characteristic" not in raw0:
            continue
        try:
            text = raw0.decode("utf-8-sig")
        except UnicodeDecodeError:
            continue

        def _repl(match: re.Match[str]) -> str:
            block = match.group(0)
            for ref in _RX_DOTTED_MD_REF.findall(block):
                if not _dotted_metadata_ref_exists(dump_root, ref):
                    return ""
            return block

        new_text = _RX_CHARACTERISTIC_BLOCK.sub(_repl, text)
        if new_text != text:
            _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
            done.append(f"характеристики:{xml_path.relative_to(dump_root).as_posix()}")
    return done


_RU_QUERY_TAG = (
    ("РегистрСведений", "InformationRegister"),
    ("РегистрНакопления", "AccumulationRegister"),
    ("РегистрБухгалтерии", "AccountingRegister"),
    ("РегистрРасчета", "CalculationRegister"),
    ("ПланВидовХарактеристик", "ChartOfCharacteristicTypes"),
    ("ПланВидовРасчета", "ChartOfCalculationTypes"),
    ("ПланСчетов", "ChartOfAccounts"),
    ("ЖурналДокументов", "DocumentJournal"),
    ("БизнесПроцесс", "BusinessProcess"),
    ("Справочник", "Catalog"),
    ("Документ", "Document"),
    ("Задача", "Task"),
)


def _first_query_metadata_object(query: str) -> tuple[str, str] | None:
    for ru, tag in _RU_QUERY_TAG:
        match = re.search(rf"(?<![\w.]){ru}\.([А-Яа-яЁёA-Za-z0-9_]+)", query)
        if match and tag in MD_TAG_TO_FOLDER:
            return tag, match.group(1)
    return None


def _stabilize_query_only_lists(dump_root: Path) -> list[str]:
    """DynamicList без MainTable: запрос заменяется списком первого объекта из текста запроса."""
    done: list[str] = []
    attr_rx = re.compile(
        r'<Attribute\s+name="([^"]+)"[^>]*>(?:(?!</Attribute>).)*</Attribute>',
        re.DOTALL,
    )
    for form_xml in dump_root.rglob("Form.xml"):
        try:
            raw0 = form_xml.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        if "cfg:DynamicList" not in text or "<MainTable>" in text and "<QueryText>" not in text:
            continue
        owners: dict[str, tuple[str, str]] = {}

        def _attr_repl(match: re.Match[str]) -> str:
            block = match.group(0)
            if "cfg:DynamicList" not in block or "<MainTable>" in block:
                return block
            if "<ManualQuery>true</ManualQuery>" not in block:
                return block
            qt = re.search(r"<QueryText>(.*?)</QueryText>", block, re.DOTALL)
            if not qt:
                return block
            pair = _first_query_metadata_object(qt.group(1))
            if pair is None:
                return block
            tag, name = pair
            folder = MD_TAG_TO_FOLDER.get(tag)
            if not folder or not (dump_root / folder / f"{name}.xml").is_file():
                return block
            owners[match.group(1)] = (tag, name)
            block = block.replace(
                "<ManualQuery>true</ManualQuery>",
                "<ManualQuery>false</ManualQuery>",
                1,
            )
            block = re.sub(r"<QueryText>.*?</QueryText>", "<QueryText/>", block, count=1, flags=re.DOTALL)
            block = block.replace(
                "</Settings>",
                f"<MainTable>{tag}.{name}</MainTable></Settings>",
                1,
            )
            return block

        new_text = attr_rx.sub(_attr_repl, text)
        if not owners:
            continue
        obj_cache: dict[tuple[str, str], str] = {}

        def _owner_text(tag: str, name: str) -> str:
            key = (tag, name)
            if key not in obj_cache:
                folder = MD_TAG_TO_FOLDER[tag]
                try:
                    obj_cache[key] = (dump_root / folder / f"{name}.xml").read_text(encoding="utf-8-sig")
                except OSError:
                    obj_cache[key] = ""
            return obj_cache[key]

        def _path_ok(path: str) -> bool:
            for list_name, (tag, name) in owners.items():
                prefix = list_name + "."
                if path.startswith(prefix):
                    field = path[len(prefix) :].split(".", 1)[0]
                    return _list_field_available(_owner_text(tag, name), tag, field)
            return True

        def _ctrl(match: re.Match[str]) -> str:
            block = match.group(0)
            dp = _RX_FORM_DATA_PATH.search(block)
            if dp and not _path_ok(dp.group(1).strip()):
                return ""
            return block

        new_text = _RX_FORM_CONTROL_WITH_DATAPATH.sub(_ctrl, new_text)
        if new_text != text:
            _write_dump_xml_preserving_bom(form_xml, new_text, raw0)
            done.append(f"списокБезТаблицы:{form_xml.relative_to(dump_root).as_posix()}")
    return done


def apply_fragment_designer_load_fixes(
    dump_root: Path,
    reference_root: Path | None,
    *,
    dump_format_version: str = "",
) -> list[str]:
    """
    Добивка фрагмента под /LoadConfigFromFiles: ввод по строке без Кода,
    группы команд, регистры без регистратора, журналы, ПВР, задачи БП.
    """
    dump_root = dump_root.resolve()
    done: list[str] = []
    ref = reference_root.resolve() if reference_root else None

    for folder in _FOLDERS_WITH_INPUT_BY_STRING:
        base = dump_root / folder
        if not base.is_dir():
            continue
        for xml_path in base.glob("*.xml"):
            try:
                raw0 = xml_path.read_bytes()
                text = raw0.decode("utf-8-sig")
            except (OSError, UnicodeDecodeError):
                continue
            if "<InputByString>" not in text:
                continue
            new_text = _repair_input_by_string_text(text)
            if new_text != text:
                _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
                done.append(f"вводПоСтроке:{xml_path.relative_to(dump_root).as_posix()}")

    used_registers = _register_keys_used_as_recorder(dump_root)
    recorder_doc = _first_document_name_in_dump(dump_root)
    ir_dir = dump_root / "InformationRegisters"
    if ir_dir.is_dir():
        for xml_path in ir_dir.glob("*.xml"):
            try:
                raw0 = xml_path.read_bytes()
                text = raw0.decode("utf-8-sig")
            except (OSError, UnicodeDecodeError):
                continue
            if "RecorderSubordinate" not in text:
                continue
            if ("InformationRegister", xml_path.stem) in used_registers:
                continue
            new_text = re.sub(
                r"<WriteMode>[^<]+</WriteMode>",
                "<WriteMode>Independent</WriteMode>",
                text,
            )
            if new_text != text:
                _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
                done.append(f"режимЗаписи:InformationRegisters/{xml_path.name}")

    missing_recorders = _missing_recorder_registers(dump_root, used_registers)
    if missing_recorders:
        if not recorder_doc:
            recorder_doc = _FRAGMENT_REGISTRAR_DOCUMENT
            _write_fragment_document(
                dump_root,
                recorder_doc,
                missing_recorders,
                posting_allow=True,
            )
            done.append(f"регистратор:документ {recorder_doc}")
            for kind, reg_name in missing_recorders:
                used_registers.add((kind, reg_name))
                done.append(f"регистратор:{kind}.{reg_name}->{recorder_doc}")
        else:
            for kind, reg_name in missing_recorders:
                if _add_register_to_document_records(dump_root, recorder_doc, kind, reg_name):
                    used_registers.add((kind, reg_name))
                    done.append(f"регистратор:{kind}.{reg_name}->{recorder_doc}")

    j_dir = dump_root / "DocumentJournals"
    if j_dir.is_dir():
        for xml_path in j_dir.glob("*.xml"):
            try:
                raw0 = xml_path.read_bytes()
                text = raw0.decode("utf-8-sig")
            except (OSError, UnicodeDecodeError):
                continue
            new_text = _filter_journal_registered_documents(text, dump_root)
            new_text = _strip_journal_columns(new_text)
            if new_text != text:
                _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
                done.append(f"журналы:DocumentJournals/{xml_path.name}")

    cvt_dir = dump_root / "ChartsOfCalculationTypes"
    if cvt_dir.is_dir():
        for xml_path in cvt_dir.glob("*.xml"):
            try:
                raw0 = xml_path.read_bytes()
                text = raw0.decode("utf-8-sig")
            except (OSError, UnicodeDecodeError):
                continue
            new_text = re.sub(
                r"<DependenceOnCalculationTypes>[^<]+</DependenceOnCalculationTypes>",
                "<DependenceOnCalculationTypes>DontUse</DependenceOnCalculationTypes>",
                text,
            )
            empty_base = (
                "<BaseCalculationTypes/>\n"
            )
            new_text = re.sub(r"(?s)<BaseCalculationTypes>.*?</BaseCalculationTypes>", empty_base, new_text)
            new_text = re.sub(r"<BaseCalculationTypes\s*/>", empty_base.strip(), new_text)
            if new_text != text:
                _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
                done.append(f"базаПВР:ChartsOfCalculationTypes/{xml_path.name}")

    bp_dir = dump_root / "BusinessProcesses"
    if bp_dir.is_dir():
        for xml_path in list(bp_dir.glob("*.xml")):
            try:
                raw0 = xml_path.read_bytes()
                text = raw0.decode("utf-8-sig")
            except (OSError, UnicodeDecodeError):
                continue
            status = _repair_business_process_task(
                dump_root,
                xml_path,
                text,
                raw0,
                ref,
                done,
                dump_format_version=dump_format_version,
            )
            if status == "ok":
                continue
            xml_path.unlink(missing_ok=True)
            _remove_child_from_configuration_xml(dump_root, "BusinessProcess", xml_path.stem)
            done.append(f"удалено:BusinessProcesses/{xml_path.name}")

    done.extend(_sanitize_unknown_refs_in_dump(dump_root))
    done.extend(_ensure_scheduled_job_module_methods(dump_root))
    done.extend(_ensure_referenced_report_common_forms(dump_root))
    done.extend(_repair_filter_criterion_content(dump_root))
    done.extend(_synthesize_dynamic_list_object_fields(dump_root))
    done.extend(_relax_dynamic_list_forms(dump_root))
    done.extend(_stabilize_query_only_lists(dump_root))
    done.extend(_strip_nested_document_datapaths(dump_root))
    done.extend(_strip_deep_reference_datapaths(dump_root))
    done.extend(_uniquify_http_service_root_urls(dump_root))
    done.extend(_ensure_ext_dimension_characteristic_plans(dump_root))
    done.extend(_strip_broken_characteristics(dump_root))
    done.extend(
        _align_cht_predefined_with_plan_type(
            dump_root, ref, dump_format_version=dump_format_version
        )
    )
    done.extend(_strip_unavailable_ext_dimension_types(dump_root))
    done.extend(
        _ensure_referenced_command_groups(
            dump_root, ref, dump_format_version=dump_format_version
        )
    )
    done.extend(_strip_unavailable_command_interface(dump_root))
    done.extend(_repair_role_rights_for_fragment(dump_root))
    group_ref = _first_command_group_ref(dump_root, ref)
    done.extend(_fill_empty_command_groups(dump_root, group_ref))
    return done


def _fragment_configuration_name(dump_root: Path) -> str:
    cfg = dump_root / "Configuration.xml"
    if not cfg.is_file():
        return ""
    try:
        text = cfg.read_text(encoding="utf-8-sig")
    except OSError:
        return ""
    m = re.search(r"<Name>([^<]+)</Name>", text)
    return m.group(1).strip() if m else ""


def _repair_role_rights_for_fragment(dump_root: Path) -> list[str]:
    """
    Rights.xml ролей ссылается на Configuration.<имя исходной КФ> и на объекты,
    которых нет во фрагменте. Конфигуратор падает
    «Неизвестный объект метаданных - Configuration.<имя>» / «Report.<имя>».
    Приводим имя конфигурации к имени фрагмента и удаляем права отсутствующих объектов.
    """
    done: list[str] = []
    roles_dir = dump_root / "Roles"
    if not roles_dir.is_dir():
        return done
    frag_name = _fragment_configuration_name(dump_root)
    present = _present_metadata_keys(dump_root)
    for rights_path in roles_dir.rglob("Rights.xml"):
        try:
            raw0 = rights_path.read_bytes()
            text = raw0.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        new_text = text
        if frag_name:
            new_text = re.sub(
                r"<name>Configuration\.[^<]+</name>",
                f"<name>Configuration.{frag_name}</name>",
                new_text,
            )

        def _drop_object(match: re.Match[str]) -> str:
            block = match.group(0)
            nm = re.search(r"<name>([^<]+)</name>", block)
            if not nm:
                return block
            ref = nm.group(1).strip()
            if ref.startswith("Configuration."):
                return block
            if "." not in ref:
                return block
            if ref in present:
                return block
            # Catalog.Есть.Attribute.ИНН и команды остаются, пока сам объект во фрагменте.
            # Вложенный объект (Subsystem.A.Subsystem.B) — отдельный файл, его не оставляем.
            parts = ref.split(".")
            parent = f"{parts[0]}.{parts[1]}" if len(parts) >= 2 else ""
            if parent in present and (len(parts) == 2 or parts[2] not in _MD_OBJECT_ROOT_TAGS):
                return block
            return ""

        new_text = re.sub(r"(?s)<object>.*?</object>", _drop_object, new_text)
        if new_text != text:
            _write_dump_xml_preserving_bom(rights_path, new_text, raw0)
            done.append(f"права:{rights_path.relative_to(dump_root).as_posix()}")
    return done


def repair_incomplete_fragment_metadata(
    dump_root: Path,
    reference_root: Path | None = None,
    *,
    dump_format_version: str = "",
) -> list[str]:
    """
    Пустые заглушки EventSubscription / ScheduledJob / журнал / БП / ПВР
    не проходят проверку конфигуратора. Берём XML из эталона или чиним на месте.
    Скопированный эталон приводится к dump_format_version.
    """
    dump_root = dump_root.resolve()
    ref = reference_root.resolve() if reference_root else None
    done: list[str] = []
    fmt = dump_format_version.strip()

    def _try_copy(folder: str, xml_path: Path) -> bool:
        if ref is None:
            return False
        return _copy_object_xml_from_reference(
            xml_path, ref, folder, xml_path.stem, dump_format_version=fmt
        )

    ev_dir = dump_root / "EventSubscriptions"
    if ev_dir.is_dir():
        for xml_path in list(ev_dir.glob("*.xml")):
            try:
                text = xml_path.read_text(encoding="utf-8-sig")
            except OSError:
                continue
            if not (
                _is_self_closing_or_empty(text, "Source")
                or _is_self_closing_or_empty(text, "Handler")
            ):
                continue
            if _try_copy("EventSubscriptions", xml_path):
                done.append(f"эталон:EventSubscriptions/{xml_path.name}")
                continue
            xml_path.unlink()
            _remove_child_from_configuration_xml(dump_root, "EventSubscription", xml_path.stem)
            done.append(f"удалено:EventSubscriptions/{xml_path.name}")

    sj_dir = dump_root / "ScheduledJobs"
    if sj_dir.is_dir():
        for xml_path in list(sj_dir.glob("*.xml")):
            try:
                text = xml_path.read_text(encoding="utf-8-sig")
            except OSError:
                continue
            if not _is_self_closing_or_empty(text, "MethodName"):
                continue
            if _try_copy("ScheduledJobs", xml_path):
                done.append(f"эталон:ScheduledJobs/{xml_path.name}")
                continue
            xml_path.unlink()
            _remove_child_from_configuration_xml(dump_root, "ScheduledJob", xml_path.stem)
            done.append(f"удалено:ScheduledJobs/{xml_path.name}")

    j_dir = dump_root / "DocumentJournals"
    if j_dir.is_dir():
        for xml_path in list(j_dir.glob("*.xml")):
            try:
                raw0 = xml_path.read_bytes()
                text = raw0.decode("utf-8-sig")
            except (OSError, UnicodeDecodeError):
                continue
            incomplete = _is_self_closing_or_empty(text, "RegisteredDocuments")
            if incomplete and _try_copy("DocumentJournals", xml_path):
                done.append(f"эталон:DocumentJournals/{xml_path.name}")
                raw0 = xml_path.read_bytes()
                text = raw0.decode("utf-8-sig")
            new_text = _filter_journal_registered_documents(text, dump_root)
            new_text = _strip_journal_columns(new_text)
            if new_text != text:
                _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
                done.append(f"журналы:DocumentJournals/{xml_path.name}")

    bp_dir = dump_root / "BusinessProcesses"
    if bp_dir.is_dir():
        for xml_path in list(bp_dir.glob("*.xml")):
            try:
                raw0 = xml_path.read_bytes()
                text = raw0.decode("utf-8-sig")
            except (OSError, UnicodeDecodeError):
                continue
            if _is_self_closing_or_empty(text, "Task") and _try_copy("BusinessProcesses", xml_path):
                done.append(f"эталон:BusinessProcesses/{xml_path.name}")
                raw0 = xml_path.read_bytes()
                text = raw0.decode("utf-8-sig")
            status = _repair_business_process_task(
                dump_root,
                xml_path,
                text,
                raw0,
                ref,
                done,
                dump_format_version=fmt,
            )
            if status == "ok":
                continue
            xml_path.unlink()
            _remove_child_from_configuration_xml(dump_root, "BusinessProcess", xml_path.stem)
            done.append(f"удалено:BusinessProcesses/{xml_path.name}")

    docs_dir = dump_root / "Documents"
    if docs_dir.is_dir():
        for xml_path in list(docs_dir.glob("*.xml")):
            try:
                raw0 = xml_path.read_bytes()
                text = raw0.decode("utf-8-sig")
            except (OSError, UnicodeDecodeError):
                continue
            if "<RegisterRecords>" not in text:
                continue
            new_text = _filter_document_register_records(text, dump_root)
            if new_text != text:
                _write_dump_xml_preserving_bom(xml_path, new_text, raw0)
                done.append(f"движения:Documents/{xml_path.name}")

    group_ref = _first_command_group_ref(dump_root, ref)
    done.extend(_fill_empty_command_groups(dump_root, group_ref))
    done.extend(
        repair_synthetic_register_stubs_from_reference(
            dump_root, ref, dump_format_version=fmt
        )
    )
    done.extend(
        repair_designer_fragment_blockers(dump_root, ref, dump_format_version=fmt)
    )
    done.extend(
        apply_fragment_designer_load_fixes(dump_root, ref, dump_format_version=fmt)
    )

    return done


def _is_synthetic_register_stub(text: str) -> bool:
    """Синтетическая заглушка регистра: одно измерение «Ключ»/«Измерение» и один ресурс."""
    if "<Dimension" not in text:
        return False
    dim_names = re.findall(
        r"(?s)<Dimension\s+uuid=\"[^\"]*\">.*?<Name>([^<]+)</Name>", text
    )
    res_names = re.findall(
        r"(?s)<Resource\s+uuid=\"[^\"]*\">.*?<Name>([^<]+)</Name>", text
    )
    if len(dim_names) != 1 or len(res_names) != 1:
        return False
    return dim_names[0].strip() in {"Ключ", "Измерение"} and res_names[0].strip() in {
        "Значение",
        "Сумма",
    }


def repair_synthetic_register_stubs_from_reference(
    dump_root: Path,
    reference_root: Path | None = None,
    *,
    dump_format_version: str = "",
) -> list[str]:
    """
    Заменяет синтетические заглушки регистров (одно измерение «Ключ»/«Измерение»)
    эталонными XML: задачи ссылаются на измерения регистра
    (AddressingDimension>InformationRegister.X.Dimension.Y) — при заглушке
    конфигуратор падает «Неизвестный объект метаданных».
    """
    dump_root = dump_root.resolve()
    if reference_root is None:
        return []
    ref = reference_root.resolve()
    done: list[str] = []
    for folder in ("InformationRegisters", "AccumulationRegisters"):
        base = dump_root / folder
        if not base.is_dir():
            continue
        for xml_path in list(base.glob("*.xml")):
            try:
                text = xml_path.read_text(encoding="utf-8-sig")
            except OSError:
                continue
            if not _is_synthetic_register_stub(text):
                continue
            if _copy_object_xml_from_reference(
                xml_path,
                ref,
                folder,
                xml_path.stem,
                dump_format_version=dump_format_version,
            ):
                done.append(f"эталон:{folder}/{xml_path.name}")
    return done

# Реквизит формы (DynamicList) → MainTable в Ext/Form.xml
_RX_DYNAMIC_LIST_ATTR = re.compile(
    r'<Attribute\s+name="([^"]+)"[^>]*>(?:(?!</Attribute>).)*?'
    r'<Settings[^>]*xsi:type\s*=\s*"DynamicList"[^>]*>(?:(?!</Settings>).)*?'
    r"<MainTable>\s*([^<]+?)\s*</MainTable>",
    re.DOTALL | re.IGNORECASE,
)

# Поля DynamicList, которые никогда не являются реквизитами MainTable (свойства платформы).
_DYNAMIC_LIST_PLATFORM_FIELDS = frozenset({"DefaultPicture"})

# Псевдонимы полей запроса / DataPath → стандартные реквизиты платформы
_QUERY_ALIAS_TO_STANDARD_ATTR: dict[str, str] = {
    "Номер": "Number",
    "Дата": "Date",
    "Ссылка": "Ref",
    "Наименование": "Description",
    "ПометкаУдаления": "DeletionMark",
    "Проведен": "Posted",
    "Владелец": "Owner",
    "Код": "Code",
    "Родитель": "Parent",
    "ЭтоГруппа": "IsFolder",
    "ИмяПредопределенныхДанных": "PredefinedDataName",
    "Предопределенный": "Predefined",
    "Description": "Description",
    "Ref": "Ref",
    "Owner": "Owner",
    "Code": "Code",
    "Number": "Number",
    "Date": "Date",
    "Posted": "Posted",
    "DeletionMark": "DeletionMark",
    "Parent": "Parent",
    "IsFolder": "IsFolder",
    "PredefinedDataName": "PredefinedDataName",
    "Predefined": "Predefined",
    "Завершен": "Completed",
    "Стартован": "Started",
    "ВедущаяЗадача": "HeadTask",
    "ТипЗначения": "ValueType",
    "Выполнена": "Executed",
    "БизнесПроцесс": "BusinessProcess",
    "ТочкаМаршрута": "RoutePoint",
}

_STANDARD_ATTRS_BY_MD_TAG: dict[str, frozenset[str]] = {
    "Catalog": frozenset(
        {
            "Ref",
            "DeletionMark",
            "IsFolder",
            "Owner",
            "Parent",
            "Description",
            "Code",
            "Predefined",
            "PredefinedDataName",
        }
    ),
    "Document": frozenset(
        {
            "Ref",
            "DeletionMark",
            "Date",
            "Number",
            "Posted",
        }
    ),
}

def _std_attr_minimal(name: str, dump_format_version: str = DEFAULT_DUMP_FORMAT_VERSION) -> str:
    trm = standard_attribute_type_reduction_line(dump_format_version)
    return (
        f'\t\t\t\t<xr:StandardAttribute name="{name}">\n'
        "\t\t\t\t\t<xr:LinkByType/>\n"
        "\t\t\t\t\t<xr:FillChecking>DontCheck</xr:FillChecking>\n"
        "\t\t\t\t\t<xr:MultiLine>false</xr:MultiLine>\n"
        "\t\t\t\t\t<xr:FillFromFillingValue>false</xr:FillFromFillingValue>\n"
        "\t\t\t\t\t<xr:CreateOnInput>Auto</xr:CreateOnInput>\n"
        f"{trm}"
        '\t\t\t\t\t<xr:MaxValue xsi:nil="true"/>\n'
        "\t\t\t\t\t<xr:ToolTip/>\n"
        "\t\t\t\t\t<xr:ExtendedEdit>false</xr:ExtendedEdit>\n"
        "\t\t\t\t\t<xr:Format/>\n"
        "\t\t\t\t\t<xr:ChoiceForm/>\n"
        "\t\t\t\t\t<xr:QuickChoice>Auto</xr:QuickChoice>\n"
        "\t\t\t\t\t<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>\n"
        "\t\t\t\t\t<xr:EditFormat/>\n"
        "\t\t\t\t\t<xr:PasswordMode>false</xr:PasswordMode>\n"
        "\t\t\t\t\t<xr:DataHistory>Use</xr:DataHistory>\n"
        "\t\t\t\t\t<xr:MarkNegatives>false</xr:MarkNegatives>\n"
        '\t\t\t\t\t<xr:MinValue xsi:nil="true"/>\n'
        "\t\t\t\t\t<xr:Synonym/>\n"
        "\t\t\t\t\t<xr:Comment/>\n"
        "\t\t\t\t\t<xr:FullTextSearch>Use</xr:FullTextSearch>\n"
        "\t\t\t\t\t<xr:ChoiceParameterLinks/>\n"
        '\t\t\t\t\t<xr:FillValue xsi:nil="true"/>\n'
        "\t\t\t\t\t<xr:Mask/>\n"
        "\t\t\t\t\t<xr:ChoiceParameters/>\n"
        "\t\t\t\t</xr:StandardAttribute>\n"
    )


def collect_dynamic_list_main_table_pairs(dump_root: Path) -> set[tuple[str, str]]:
    """Пары (тип метаданных, имя) из MainTable реквизитов DynamicList в формах фрагмента."""
    dump_root = dump_root.resolve()
    if not dump_root.is_dir():
        return set()
    pairs: set[tuple[str, str]] = set()
    for form_xml in dump_root.rglob("Form.xml"):
        try:
            text = form_xml.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for m in _RX_DYNAMIC_LIST_ATTR.finditer(text):
            pair = _pair_from_md_object_ref(m.group(2).strip())
            if pair:
                pairs.add(pair)
    return pairs


_RX_DATA_PATH = re.compile(
    r"<DataPath[^>]*>([^<]+)</DataPath>|<xr:DataPath[^>]*>([^<]+)</xr:DataPath>"
)

# Дочерние объекты метаданных, не нужные для проверки DataPath DynamicList
_TRIM_CHILD_LOCAL_NAMES = frozenset(
    {
        "TabularSection",
        "Form",
        "Command",
        "Template",
        "AddressingAttribute",
        "Characteristic",
        "Resource",
        "Dimension",
        "AccountingFlag",
        "ExtDimensionAccountingFlag",
        "Recalculation",
        "Column",
        "LineNumber",
    }
)


_QUERY_PREFIX_TO_MD_TAG: dict[str, str] = {
    "РегистрСведений": "InformationRegister",
    "РегистрНакопления": "AccumulationRegister",
    "РегистрБухгалтерии": "AccountingRegister",
    "РегистрРасчета": "CalculationRegister",
    "Справочник": "Catalog",
    "Документ": "Document",
    "Перечисление": "Enum",
    "ПланВидовХарактеристик": "ChartOfCharacteristicTypes",
    "ПланСчетов": "ChartOfAccounts",
    "InformationRegister": "InformationRegister",
    "AccumulationRegister": "AccumulationRegister",
    "AccountingRegister": "AccountingRegister",
    "CalculationRegister": "CalculationRegister",
    "Catalog": "Catalog",
    "Document": "Document",
    "Enum": "Enum",
    "ChartOfCharacteristicTypes": "ChartOfCharacteristicTypes",
    "ChartOfAccounts": "ChartOfAccounts",
}

_RX_QUERY_MD_PREFIXED = re.compile(
    r"(РегистрСведений|РегистрНакопления|РегистрБухгалтерии|РегистрРасчета|"
    r"Справочник|Документ|Перечисление|ПланВидовХарактеристик|ПланСчетов|"
    r"InformationRegister|AccumulationRegister|AccountingRegister|CalculationRegister|"
    r"Catalog|Document|Enum|ChartOfCharacteristicTypes|ChartOfAccounts)\."
    r"([А-Яа-яA-Za-z0-9_]+)"
)


def _is_query_keyword_at(text: str, pos: int, keyword: str) -> bool:
    """Ключевое слово языка запросов 1С на позиции pos (границы — не буква/цифра/_)."""
    n = len(keyword)
    if pos < 0 or pos + n > len(text):
        return False
    if text[pos : pos + n].upper() != keyword.upper():
        return False
    if pos > 0 and (text[pos - 1].isalnum() or text[pos - 1] == "_"):
        return False
    end = pos + n
    if end < len(text) and (text[end].isalnum() or text[end] == "_"):
        return False
    return True


def _extract_query_select_body(query_text: str) -> str:
    """Тело списка полей после ВЫБРАТЬ … до ИЗ (верхний уровень)."""
    text = (
        query_text.replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("\r\n", "\n")
        .replace("\r", "\n")
    )
    # ВЫБРАТЬ [РАЗРЕШЕННЫЕ] [РАЗЛИЧНЫЕ] ...
    m = re.search(
        r"(?is)\bВЫБРАТЬ\b(?:\s+РАЗРЕШЕННЫЕ)?(?:\s+РАЗЛИЧНЫЕ)?\s*",
        text,
    )
    if not m:
        m = re.search(r"(?is)\bSELECT\b(?:\s+ALLOWED)?(?:\s+DISTINCT)?\s*", text)
    if not m:
        return ""
    start = m.end()
    depth_paren = 0
    depth_case = 0
    i = start
    while i < len(text):
        if depth_paren == 0 and depth_case == 0:
            if _is_query_keyword_at(text, i, "ИЗ") or _is_query_keyword_at(
                text, i, "FROM"
            ):
                return text[start:i].strip()
        if text[i] == "(":
            depth_paren += 1
            i += 1
            continue
        if text[i] == ")":
            depth_paren = max(0, depth_paren - 1)
            i += 1
            continue
        if _is_query_keyword_at(text, i, "ВЫБОР"):
            depth_case += 1
            i += len("ВЫБОР")
            continue
        if _is_query_keyword_at(text, i, "CASE"):
            depth_case += 1
            i += len("CASE")
            continue
        if _is_query_keyword_at(text, i, "КОНЕЦ"):
            depth_case = max(0, depth_case - 1)
            i += len("КОНЕЦ")
            continue
        if _is_query_keyword_at(text, i, "END"):
            depth_case = max(0, depth_case - 1)
            i += len("END")
            continue
        i += 1
    return text[start:].strip()


def _split_query_select_items(select_body: str) -> list[str]:
    """Элементы SELECT по запятым верхнего уровня (с учётом ВЫБОР/скобок)."""
    parts: list[str] = []
    start = 0
    depth_paren = 0
    depth_case = 0
    i = 0
    text = select_body
    while i < len(text):
        if text[i] == "(":
            depth_paren += 1
            i += 1
            continue
        if text[i] == ")":
            depth_paren = max(0, depth_paren - 1)
            i += 1
            continue
        if _is_query_keyword_at(text, i, "ВЫБОР"):
            depth_case += 1
            i += len("ВЫБОР")
            continue
        if _is_query_keyword_at(text, i, "CASE"):
            depth_case += 1
            i += len("CASE")
            continue
        if _is_query_keyword_at(text, i, "КОНЕЦ"):
            depth_case = max(0, depth_case - 1)
            i += len("КОНЕЦ")
            continue
        if _is_query_keyword_at(text, i, "END"):
            depth_case = max(0, depth_case - 1)
            i += len("END")
            continue
        if text[i] == "," and depth_paren == 0 and depth_case == 0:
            part = text[start:i].strip()
            if part:
                parts.append(part)
            start = i + 1
            i += 1
            continue
        i += 1
    tail = text[start:].strip()
    if tail:
        parts.append(tail)
    return parts


_RX_SELECT_ITEM_ALIAS = re.compile(
    r"(?is)^(.*?)\s+(?:КАК|AS)\s+([А-Яа-яA-Za-z_][А-Яа-яA-Za-z0-9_]*)\s*$",
    re.DOTALL,
)
_RX_SIMPLE_QUERY_FIELD = re.compile(
    r"^(?:([А-Яа-яA-Za-z_][А-Яа-яA-Za-z0-9_]*)\.)?"
    r"([А-Яа-яA-Za-z_][А-Яа-яA-Za-z0-9_]*)$"
)


def _main_table_query_aliases(
    query_text: str, main_object_name: str | None
) -> set[str]:
    """Имена таблицы в запросе для MainTable: имя объекта + КАК-псевдонимы ИЗ/JOIN."""
    if not main_object_name:
        return set()
    aliases = {main_object_name}
    text = (
        query_text.replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
    )
    for m in re.finditer(
        r"(?:Справочник|Документ|Catalog|Document)\."
        + re.escape(main_object_name)
        + r"(?:\.[А-Яа-яA-Za-z0-9_]+)?"
        r"(?:\s+КАК|\s+AS)\s+([А-Яа-яA-Za-z0-9_]+)",
        text,
        flags=re.IGNORECASE,
    ):
        aliases.add(m.group(1))
    return aliases


def analyze_query_select_alias_map(
    query_text: str,
    *,
    main_object_name: str | None = None,
) -> dict[str, str | None]:
    """
    По SELECT ManualQuery: имя поля списка (alias) → реквизит MainTable или None.

    None — поле вычисляемое / из другой таблицы JOIN: в метаданные MainTable не добавлять.
    Если alias совпадает с реквизитом MainTable (Таблица.Реквизит КАК Реквизит) —
    значение = имя реквизита.
    Если переименование (Таблица.Реквизит КАК Псевдоним) — значение = Реквизит.
    """
    result: dict[str, str | None] = {}
    main_aliases = _main_table_query_aliases(query_text, main_object_name)
    for part in re.split(
        r"(?is)\bОБЪЕДИНИТЬ(?:\s+ВСЕ)?\b|\bUNION(?:\s+ALL)?\b",
        query_text,
    ):
        body = _extract_query_select_body(part)
        if not body:
            continue
        for raw in _split_query_select_items(body):
            item = re.sub(r"\s+", " ", raw.strip())
            if not item:
                continue
            am = _RX_SELECT_ITEM_ALIAS.match(item)
            if am:
                expr = am.group(1).strip()
                alias = am.group(2).strip()
            else:
                expr = item
                sm0 = _RX_SIMPLE_QUERY_FIELD.match(expr)
                if not sm0:
                    continue
                alias = sm0.group(2)
            sm = _RX_SIMPLE_QUERY_FIELD.match(expr)
            if not sm:
                # Вычисляемое: если уже был реквизит — оставляем None (строже).
                result[alias] = None
                continue
            table, field = sm.group(1), sm.group(2)
            if main_aliases and table and table not in main_aliases:
                result[alias] = None
                continue
            if alias in result and result[alias] is None:
                continue
            result[alias] = field
    return result


def resolve_dynamic_list_datapath_to_metadata_field(
    field: str,
    alias_map: dict[str, str | None],
) -> str | None:
    """
    DataPath-поле списка → имя реквизита MainTable для добора, либо None (пропуск).
    Пустой alias_map — автозапрос без ManualQuery: поле считается реквизитом.
    """
    if not field or field in _DYNAMIC_LIST_PLATFORM_FIELDS:
        return None
    if not alias_map:
        return field
    if field in alias_map:
        return alias_map[field]
    # DataPath часто на англ. std (Description), а SELECT — Наименование / Владелец.
    std_target = _QUERY_ALIAS_TO_STANDARD_ATTR.get(field, field)
    for alias, meta in alias_map.items():
        if meta is None:
            continue
        if alias == field or meta == field:
            return meta
        if _QUERY_ALIAS_TO_STANDARD_ATTR.get(alias, alias) == std_target:
            return meta
        if _QUERY_ALIAS_TO_STANDARD_ATTR.get(meta, meta) == std_target:
            return meta
    return None


def _fields_from_query_text_for_object(query_text: str, object_name: str) -> set[str]:
    """Реквизиты MainTable, на которые ссылается ManualQuery (имя/псевдоним.Поле)."""
    fields: set[str] = set()
    for alias in _main_table_query_aliases(query_text, object_name):
        for m in re.finditer(
            rf"(?<![\w.]){re.escape(alias)}\.([А-Яа-яA-Za-z0-9_]+)",
            query_text,
        ):
            field = m.group(1)
            if field and field not in _DYNAMIC_LIST_PLATFORM_FIELDS:
                fields.add(field)
    return fields


def collect_manual_query_metadata_pairs(dump_root: Path) -> set[tuple[str, str]]:
    """Пары метаданных из QueryText DynamicList (регистры, перечисления и т.п.)."""
    dump_root = dump_root.resolve()
    pairs: set[tuple[str, str]] = set()
    for form_xml in dump_root.rglob("Form.xml"):
        try:
            text = form_xml.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for qt in re.findall(r"<QueryText>(.*?)</QueryText>", text, flags=re.DOTALL):
            for pref, name in _RX_QUERY_MD_PREFIXED.findall(qt):
                tag = _QUERY_PREFIX_TO_MD_TAG.get(pref)
                if tag and name:
                    pairs.add((tag, name))
    return pairs


def _query_alias_to_md_pair(query_text: str) -> dict[str, tuple[str, str]]:
    """КАК Alias / имя объекта → (MdTag, ObjName) из ИЗ/JOIN."""
    text = (
        query_text.replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
    )
    mapping: dict[str, tuple[str, str]] = {}
    for m in re.finditer(
        r"(РегистрСведений|РегистрНакопления|РегистрБухгалтерии|РегистрРасчета|"
        r"Справочник|Документ|"
        r"InformationRegister|AccumulationRegister|AccountingRegister|CalculationRegister|"
        r"Catalog|Document)\."
        r"([А-Яа-яA-Za-z0-9_]+)"
        r"(?:\.[А-Яа-яA-Za-z0-9_]+)?"
        r"(?:\s+КАК|\s+AS)\s+([А-Яа-яA-Za-z0-9_]+)",
        text,
        flags=re.IGNORECASE,
    ):
        tag = _QUERY_PREFIX_TO_MD_TAG.get(m.group(1))
        if not tag:
            continue
        name = m.group(2)
        alias = m.group(3)
        mapping[alias] = (tag, name)
        mapping[name] = (tag, name)
    return mapping


def _lookup_field_catalog_or_document_ref(
    obj_xml: Path, field_name: str
) -> tuple[str, str] | None:
    """Тип cfg:CatalogRef/DocumentRef у Dimension/Resource/Attribute с именем field_name.

    Составной тип (несколько Ref) не угадываем — иначе поле с несколькими DocumentRef
    тянет случайный Document.* и каскад нумераторов.
    """
    if not obj_xml.is_file():
        return None
    try:
        text = obj_xml.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None
    for kind in ("Dimension", "Resource", "Attribute"):
        for m in re.finditer(
            rf'(?s)<{kind}\s+uuid="[^"]*">.*?</{kind}>',
            text,
        ):
            block = m.group(0)
            nm = re.search(r"<Name>([^<]+)</Name>", block)
            if not nm or nm.group(1).strip() != field_name:
                continue
            refs = re.findall(
                r"<v8:Type>cfg:(CatalogRef|DocumentRef)\.([^<]+)</v8:Type>",
                block,
            )
            if len(refs) != 1:
                return None
            rkind, rname = refs[0]
            tag = "Catalog" if rkind == "CatalogRef" else "Document"
            return (tag, rname.strip())
    return None


def collect_query_nested_ref_field_needs(
    forms_dump: Path,
    metadata_dump: Path,
    reference_root: Path,
) -> dict[tuple[str, str], set[str]]:
    """
    Alias[.Ссылка].RefField.Attr в QueryText → реквизиты на типе RefField.
    Пример: Alias.RefAttr.NestedField → Catalog.SomeCatalog.
    """
    forms_dump = forms_dump.resolve()
    metadata_dump = metadata_dump.resolve()
    reference_root = reference_root.resolve()
    needs: dict[tuple[str, str], set[str]] = {}
    for form_xml in forms_dump.rglob("Form.xml"):
        try:
            text = form_xml.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for qt in re.findall(r"<QueryText>(.*?)</QueryText>", text, flags=re.DOTALL):
            aliases = _query_alias_to_md_pair(qt)
            if not aliases:
                continue
            for m in re.finditer(
                r"(?<![\w.])([А-Яа-яA-Za-z0-9_]+)\."
                r"(?:(?:Ссылка|Ref)\.)?"
                r"([А-Яа-яA-Za-z0-9_]+)\."
                r"([А-Яа-яA-Za-z0-9_]+)",
                qt,
            ):
                alias, mid, leaf = m.group(1), m.group(2), m.group(3)
                pair = aliases.get(alias)
                if not pair:
                    continue
                if leaf in _DYNAMIC_LIST_PLATFORM_FIELDS:
                    continue
                tag, name = pair
                folder = MD_TAG_TO_FOLDER.get(tag)
                if not folder:
                    continue
                obj_xml = metadata_dump / folder / f"{name}.xml"
                if not obj_xml.is_file():
                    obj_xml = reference_root / folder / f"{name}.xml"
                ref_pair = _lookup_field_catalog_or_document_ref(obj_xml, mid)
                if not ref_pair:
                    continue
                needs.setdefault(ref_pair, set()).add(leaf)
    return needs


def enrich_query_nested_ref_attributes(
    forms_dump: Path,
    main_dump: Path,
    main_ref: Path,
) -> list[str]:
    """Добор реквизитов справочников/документов по цепочкам Alias.Ref.Attr в QueryText."""
    needs = collect_query_nested_ref_field_needs(forms_dump, main_dump, main_ref)
    pulled: list[str] = []
    for (tag, name), fields in sorted(needs.items()):
        if tag not in {"Catalog", "Document"}:
            continue
        folder = MD_TAG_TO_FOLDER.get(tag)
        if not folder:
            continue
        dst_xml = main_dump / folder / f"{name}.xml"
        ref_xml = main_ref / folder / f"{name}.xml"
        if not ref_xml.is_file():
            continue
        if not dst_xml.is_file():
            # Документы не создаём заглушками (нумераторы/BasedOn); только справочники.
            if tag != "Catalog":
                continue
            if _write_minimized_main_table_from_reference(
                ref_xml=ref_xml,
                dst_xml=dst_xml,
                needed_fields=set(fields),
                overwrite=True,
            ):
                print(
                    f"pull-dynamic-list: query-nested {tag}.{name}: "
                    f"{', '.join(sorted(fields))}",
                    file=sys.stderr,
                )
                pulled.append(f"main-query-nested:{folder}/{name}.xml")
            continue
        added = enrich_metadata_xml_for_dynamic_list_fields(
            dst_xml, set(fields), [ref_xml], md_tag=tag
        )
        if added:
            print(
                f"pull-dynamic-list: query-nested + {tag}.{name}: {', '.join(added)}",
                file=sys.stderr,
            )
            pulled.append(f"main-query-nested:{folder}/{name}.xml#enrich")
    return pulled


_RX_QUERY_DOC_TABULAR = re.compile(
    r"(?:Документ|Document)\.([А-Яа-яA-Za-z0-9_]+)\.([А-Яа-яA-Za-z0-9_]+)"
)


def _reference_document_has_tabular_section(ref_xml: Path, ts_name: str) -> bool:
    if not ref_xml.is_file():
        return False
    try:
        text = ref_xml.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return False
    # Только имя самой ТЧ в Properties, не колонки внутри неё.
    ts_names = set(
        re.findall(
            r"(?s)<TabularSection\s+uuid=\"[^\"]*\">\s*"
            r"(?:<InternalInfo/>|<InternalInfo>.*?</InternalInfo>)?\s*"
            r"<Properties>\s*<Name>([^<]+)</Name>",
            text,
        )
    )
    return ts_name in ts_names


def collect_documents_needing_full_bundle_for_query(
    dump_root: Path,
    reference_root: Path,
) -> set[str]:
    """Имена документов, у которых в QueryText есть обращение к ТЧ — нужен полный XML из эталона."""
    dump_root = dump_root.resolve()
    reference_root = reference_root.resolve()
    names: set[str] = set()
    for form_xml in dump_root.rglob("Form.xml"):
        try:
            text = form_xml.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for qt in re.findall(r"<QueryText>(.*?)</QueryText>", text, flags=re.DOTALL):
            for doc_name, child in _RX_QUERY_DOC_TABULAR.findall(qt):
                ref_xml = reference_root / "Documents" / f"{doc_name}.xml"
                if _reference_document_has_tabular_section(ref_xml, child):
                    names.add(doc_name)
    return names


def restore_full_metadata_object_from_reference(
    *,
    dump_root: Path,
    reference_root: Path,
    tag: str,
    name: str,
) -> list[str]:
    """Копирует .xml и каталог объекта из эталона (полный bundle)."""
    folder = MD_TAG_TO_FOLDER.get(tag)
    if not folder:
        return []
    ref_xml = reference_root / folder / f"{name}.xml"
    if not ref_xml.is_file():
        return []
    dst_xml = dump_root / folder / f"{name}.xml"
    dst_dir = dump_root / folder / name
    ref_dir = reference_root / folder / name
    pulled: list[str] = []
    dst_xml.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(ref_xml, dst_xml)
    pulled.append(f"{folder}/{name}.xml#full")
    if ref_dir.is_dir():
        if dst_dir.is_dir():
            shutil.rmtree(dst_dir, ignore_errors=True)
        shutil.copytree(ref_dir, dst_dir)
        pulled.append(f"{folder}/{name}/#full-dir")
    return pulled


def dump_object_missing_tabular_sections_vs_reference(
    dump_xml: Path,
    ref_xml: Path,
) -> bool:
    """True, если в эталоне есть ТЧ, а в выгрузке их нет (типичная порча minimize)."""
    if not ref_xml.is_file() or not dump_xml.is_file():
        return False
    try:
        ref_t = ref_xml.read_text(encoding="utf-8", errors="replace")
        dump_t = dump_xml.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return False
    return "<TabularSection" in ref_t and "<TabularSection" not in dump_t


def collect_dynamic_list_field_needs(dump_root: Path) -> dict[tuple[str, str], set[str]]:
    """(MdTag, ObjName) -> имена реквизитов MainTable для добора.

    DataPath резолвится через SELECT ManualQuery:
      — вычисляемые поля / поля JOIN → не добавляются;
      — «Реквизит КАК Псевдоним» → в needs попадает Реквизит.
    Ссылки Object.Field в тексте запроса по-прежнему дают потребности метаданных.
    """
    dump_root = dump_root.resolve()
    needs: dict[tuple[str, str], set[str]] = {}
    nested_cross_fields: set[str] = set()

    # Attribute name → (MainTable pair, QueryText)
    _rx_dl = re.compile(
        r'<Attribute\s+name="([^"]+)"[^>]*>'
        r"(?:(?!</Attribute>).)*?"
        r'<Settings[^>]*xsi:type\s*=\s*"DynamicList"[^>]*>'
        r"(.*?)"
        r"</Settings>",
        re.DOTALL | re.IGNORECASE,
    )

    for form_xml in dump_root.rglob("Form.xml"):
        try:
            text = form_xml.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        list_info: dict[str, tuple[tuple[str, str], str]] = {}
        for m in _rx_dl.finditer(text):
            list_name = m.group(1)
            settings = m.group(2)
            mt = re.search(r"<MainTable>\s*([^<]+?)\s*</MainTable>", settings, re.I)
            if not mt:
                continue
            pair = _pair_from_md_object_ref(mt.group(1).strip())
            if not pair:
                continue
            qt_m = re.search(r"<QueryText>(.*?)</QueryText>", settings, re.DOTALL)
            qt = qt_m.group(1) if qt_m else ""
            list_info[list_name] = (pair, qt)
        if not list_info:
            continue

        alias_maps: dict[str, dict[str, str | None]] = {}
        for list_name, (pair, qt) in list_info.items():
            alias_maps[list_name] = (
                analyze_query_select_alias_map(qt, main_object_name=pair[1])
                if qt.strip()
                else {}
            )

        for m in _RX_DATA_PATH.finditer(text):
            path = (m.group(1) or m.group(2) or "").strip()
            if not path:
                continue
            for list_name, (pair, _qt) in list_info.items():
                prefix = f"{list_name}."
                if not path.startswith(prefix):
                    continue
                rest = path[len(prefix) :]
                if not rest:
                    continue
                parts = rest.split(".")
                field = parts[0]
                resolved = resolve_dynamic_list_datapath_to_metadata_field(
                    field, alias_maps.get(list_name, {})
                )
                if resolved:
                    needs.setdefault(pair, set()).add(resolved)
                if len(parts) >= 2 and field in {"Ссылка", "Ref"}:
                    nested = parts[1]
                    if nested and nested not in _DYNAMIC_LIST_PLATFORM_FIELDS:
                        # Вложенный путь Список.Ссылка.X — реквизит объекта
                        needs.setdefault(pair, set()).add(nested)

        for list_name, (pair, qt) in list_info.items():
            if not qt.strip():
                continue
            _tag, obj_name = pair
            for field in _fields_from_query_text_for_object(qt, obj_name):
                needs.setdefault(pair, set()).add(field)
            for nm in re.finditer(
                rf"(?<![\w.]){re.escape(obj_name)}\."
                rf"([А-Яа-яA-Za-z0-9_]+)\.([А-Яа-яA-Za-z0-9_]+)",
                qt,
            ):
                needs.setdefault(pair, set()).add(nm.group(1))
                nested = nm.group(2)
                if nested and nested not in _DYNAMIC_LIST_PLATFORM_FIELDS:
                    nested_cross_fields.add(nested)

    if nested_cross_fields:
        for pair in collect_dynamic_list_main_table_pairs(dump_root):
            if pair[0] == "Document":
                needs.setdefault(pair, set()).update(nested_cross_fields)
    return needs


def pull_manual_query_objects_into_main_dump(
    extension_dump: Path,
    main_reference_root: Path,
    main_dump_root: Path,
    *,
    skip_pairs: set[tuple[str, str]] | None = None,
) -> list[str]:
    """
    Добор в основную выгрузку объектов из QueryText форм расширения
    (перечисления, регистры сведений и т.п.) — по аналогии с добором MainTable из эталона.
    """
    extension_dump = extension_dump.resolve()
    main_reference_root = main_reference_root.resolve()
    main_dump_root = main_dump_root.resolve()
    skip = skip_pairs or set()
    # MainTable уже обрабатывается отдельно
    skip |= collect_dynamic_list_main_table_pairs(extension_dump)
    pulled: list[str] = []
    for tag, name in sorted(collect_manual_query_metadata_pairs(extension_dump)):
        if (tag, name) in skip:
            continue
        folder = MD_TAG_TO_FOLDER.get(tag)
        if not folder:
            continue
        ref_xml = main_reference_root / folder / f"{name}.xml"
        dst_xml = main_dump_root / folder / f"{name}.xml"
        if not ref_xml.is_file():
            continue
        # Регистры из QueryText перезаписываем санитизированной копией (Indexing/Type).
        if dst_xml.is_file() and tag not in {
            "InformationRegister",
            "AccumulationRegister",
            "AccountingRegister",
            "CalculationRegister",
        }:
            continue
        dst_xml.parent.mkdir(parents=True, exist_ok=True)
        if tag in {"Enum", "StyleItem", "Language", "SessionParameter"}:
            shutil.copy2(ref_xml, dst_xml)
        elif tag in {
            "InformationRegister",
            "AccumulationRegister",
            "AccountingRegister",
            "CalculationRegister",
        }:
            # Для JOIN: измерения/ресурсы без форм; DocumentRef в типах сужаем до MainTable.
            raw = ref_xml.read_bytes()
            try:
                text = raw.decode("utf-8-sig")
            except UnicodeDecodeError:
                text = raw.decode("utf-8", errors="replace")
            for trim_tag in ("Form", "Command", "Template"):
                text = re.sub(
                    rf'(?s)\s*<{trim_tag}\s+uuid="[^"]*">.*?</{trim_tag}>',
                    "",
                    text,
                )
                text = re.sub(rf"\s*<{trim_tag}>[^<]*</{trim_tag}>", "", text)
            # Убрать лишние Attribute регистра (оставляем Dimension/Resource)
            text = re.sub(
                r'(?s)\s*<Attribute\s+uuid="[^"]*">.*?</Attribute>',
                "",
                text,
            )
            main_docs = {
                n
                for t, n in collect_dynamic_list_main_table_pairs(extension_dump)
                if t == "Document"
            }

            def _narrow_ir_type(m: re.Match[str]) -> str:
                inner = m.group(1)
                kept: list[str] = []
                for tm in re.finditer(r"<v8:Type>([^<]+)</v8:Type>", inner):
                    val = tm.group(1).strip()
                    dm = re.match(r"cfg:DocumentRef\.([А-Яа-яA-Za-z0-9_]+)$", val)
                    if dm and main_docs and dm.group(1) not in main_docs:
                        continue
                    kept.append(tm.group(0))
                if not kept:
                    fallback = next(iter(main_docs), None)
                    if fallback:
                        return (
                            "<Type>\n\t\t\t\t\t\t"
                            f"<v8:Type>cfg:DocumentRef.{fallback}</v8:Type>"
                            "\n\t\t\t\t\t</Type>"
                        )
                    return (
                        "<Type>\n\t\t\t\t\t\t"
                        "<v8:Type>xs:string</v8:Type>\n\t\t\t\t\t</Type>"
                    )
                body = "".join(f"\n\t\t\t\t\t\t{x}" for x in kept)
                return f"<Type>{body}\n\t\t\t\t\t</Type>"

            text = re.sub(r"(?s)<Type>(.*?)</Type>", _narrow_ir_type, text)
            # После сужения Type индексация эталона часто недопустима (модалка конфигуратора).
            text = re.sub(
                r"<Indexing>[^<]*</Indexing>",
                "<Indexing>DontIndex</Indexing>",
                text,
            )
            text = re.sub(
                r"<FullTextSearch>[^<]*</FullTextSearch>",
                "<FullTextSearch>DontUse</FullTextSearch>",
                text,
            )
            data = text.encode("utf-8")
            if not data.startswith(b"\xef\xbb\xbf"):
                data = b"\xef\xbb\xbf" + data
            dst_xml.write_bytes(data)
        else:
            # Документ/справочник из FROM/JOIN — минимальная заглушка без лишних ChildObjects
            if not _write_minimized_main_table_from_reference(
                ref_xml=ref_xml,
                dst_xml=dst_xml,
                needed_fields=set(),
                overwrite=False,
            ):
                continue
        print(
            f"pull-dynamic-list: query-deps main {tag}.{name} из эталона основной КФ",
            file=sys.stderr,
        )
        pulled.append(f"main-query:{folder}/{name}.xml")
    # Цепочки Alias.RefAttr.NestedField — иначе QueryText ManualQuery не компилируется
    # и DataPath списка «ломается».
    pulled.extend(
        enrich_query_nested_ref_attributes(
            extension_dump, main_dump_root, main_reference_root
        )
    )
    return pulled


def collect_full_bundle_object_pairs(dump_root: Path) -> set[tuple[str, str]]:
    """(MdTag, ObjName) для объектов с каталогом <TypeFolder>/<Name>/ — полная выгрузка, не для minimize."""
    dump_root = dump_root.resolve()
    pairs: set[tuple[str, str]] = set()
    for tag, folder in MD_TAG_TO_FOLDER.items():
        type_dir = dump_root / folder
        if not type_dir.is_dir():
            continue
        for child in type_dir.iterdir():
            if child.is_dir():
                pairs.add((tag, child.name))
    return pairs


def pairs_from_archive_paths(
    paths: list[str],
    *,
    config_root: str | None = None,
) -> set[tuple[str, str]]:
    """Пары метаданных из путей sync/archive: <ConfigRoot>/<TypeFolder>/<Name>[.xml]."""
    pairs: set[tuple[str, str]] = set()
    for raw in paths:
        p = raw.replace("\\", "/").strip()
        if not p:
            continue
        parts = p.split("/")
        if len(parts) < 3:
            continue
        if config_root is not None and parts[0] != config_root:
            continue
        folder = parts[1]
        tag = FOLDER_TO_MD_TAG.get(folder)
        if not tag:
            continue
        obj_part = parts[2]
        name = obj_part[:-4] if obj_part.endswith(".xml") else obj_part
        if name:
            pairs.add((tag, name))
    return pairs


def _minimize_main_table_metadata_bytes(
    raw: bytes,
    *,
    needed_fields: set[str],
    allowed_document_type_names: set[str] | None = None,
) -> bytes | None:
    """Урезает ChildObjects в сыром XML, сохраняя исходные namespace-префиксы."""
    try:
        text = raw.decode("utf-8-sig")
    except UnicodeDecodeError:
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            return None

    for tag in _TRIM_CHILD_LOCAL_NAMES:
        text = re.sub(
            rf'(?s)\s*<{tag}\s+uuid="[^"]*">.*?</{tag}>',
            "",
            text,
        )
        text = re.sub(rf"\s*<{tag}>[^<]*</{tag}>", "", text)

    allowed_docs = allowed_document_type_names

    def _narrow_types(block: str) -> str:
        """Убирает cfg:DocumentRef.* вне allowed — иначе каскад заглушек по составному типу."""
        if not allowed_docs:
            return block

        def _type_block_repl(m: re.Match[str]) -> str:
            inner = m.group(1)
            kept: list[str] = []
            for tm in re.finditer(r"<v8:Type>([^<]+)</v8:Type>", inner):
                val = tm.group(1).strip()
                dm = re.match(r"cfg:DocumentRef\.([А-Яа-яA-Za-z0-9_]+)$", val)
                if dm and dm.group(1) not in allowed_docs:
                    continue
                kept.append(tm.group(0))
            if not kept:
                return (
                    "<Type>\n\t\t\t\t\t\t<v8:Type>xs:string</v8:Type>\n\t\t\t\t\t</Type>"
                )
            body = "".join(f"\n\t\t\t\t\t\t{x}" for x in kept)
            return f"<Type>{body}\n\t\t\t\t\t</Type>"

        return re.sub(r"(?s)<Type>(.*?)</Type>", _type_block_repl, block, count=1)

    def _attribute_replacer(match: re.Match[str]) -> str:
        block = match.group(0)
        name_m = re.search(r"<Name>([^<]+)</Name>", block)
        if not name_m:
            return ""
        if name_m.group(1).strip() not in needed_fields:
            return ""
        if "TabularSection" in block or ".Form." in block:
            return ""
        block = re.sub(
            r"(?s)<ChoiceParameterLinks>.*?</ChoiceParameterLinks>",
            "<ChoiceParameterLinks/>",
            block,
        )
        block = re.sub(r"(?s)<LinkByType>.*?</LinkByType>", "<LinkByType/>", block)
        block = re.sub(r"(?s)<xr:DataPath[^>]*>.*?</xr:DataPath>", "", block)
        # Урезанный Type часто несовместим с Indexing из эталона → модалка конфигуратора.
        block = re.sub(
            r"<Indexing>[^<]*</Indexing>",
            "<Indexing>DontIndex</Indexing>",
            block,
        )
        block = re.sub(
            r"<FullTextSearch>[^<]*</FullTextSearch>",
            "<FullTextSearch>DontUse</FullTextSearch>",
            block,
        )
        block = _narrow_types(block)
        return block

    text = re.sub(
        r'(?s)\s*<Attribute\s+uuid="[^"]*">.*?</Attribute>',
        _attribute_replacer,
        text,
    )

    # Заглушка MainTable не должна тянуть движения регистров (каскад AccountingRegister/бит_*).
    text = re.sub(
        r"(?s)\s*<RegisterRecords>.*?</RegisterRecords>",
        "\n\t\t\t<RegisterRecords/>",
        text,
    )
    text = re.sub(r"\s*<RegisterRecords\s*/>", "\n\t\t\t<RegisterRecords/>", text)

    # Без файла нумератора конфигуратор: «Неизвестный объект метаданных — DocumentNumerator.*».
    text = re.sub(r"<Numerator>[^<]*</Numerator>", "<Numerator/>", text)

    text = re.sub(
        r"(?s)\s*<Characteristics>.*?</Characteristics>",
        "\n\t\t\t<Characteristics/>",
        text,
    )
    # InputByString на урезанные Attribute часто даёт «неверное поле для ввода по строке».
    text = re.sub(
        r"\s*<xr:Field>[^<]*\.Attribute\.[^<]+</xr:Field>",
        "",
        text,
    )
    for prop in (
        "DefaultObjectForm",
        "DefaultListForm",
        "DefaultChoiceForm",
        "DefaultFolderForm",
        "AuxiliaryObjectForm",
        "AuxiliaryListForm",
        "AuxiliaryChoiceForm",
        "AuxiliaryFolderForm",
    ):
        text = re.sub(rf"\s*<{prop}>[^<]*</{prop}>", f"\n\t\t\t<{prop}/>", text)

    out = text.encode("utf-8")
    if raw.startswith(b"\xef\xbb\xbf") and not out.startswith(b"\xef\xbb\xbf"):
        out = b"\xef\xbb\xbf" + out
    return out


def _xml_is_adopted_object(text: str) -> bool:
    return "<ObjectBelonging>Adopted</ObjectBelonging>" in text


def _attribute_names_in_metadata_xml(text: str) -> set[str]:
    names: set[str] = set()
    for m in re.finditer(
        r'(?s)<Attribute\s+uuid="[^"]*">.*?<Name>([^<]+)</Name>',
        text,
    ):
        names.add(m.group(1).strip())
    # Табличные части (и их реквизиты), измерения/ресурсы занимают имя в том же
    # пространстве, что и реквизиты: добавлять одноимённый Attribute нельзя.
    for tag in ("TabularSection", "Dimension", "Resource", "AddressingAttribute"):
        for m in re.finditer(
            rf'(?s)<{tag}\s+uuid="[^"]*">.*?<Name>([^<]+)</Name>',
            text,
        ):
            names.add(m.group(1).strip())
    for m in re.finditer(r'<xr:StandardAttribute\s+name="([^"]+)"', text):
        names.add(m.group(1).strip())
    return names


def _extract_named_attribute_outer_xml(text: str, attr_name: str) -> str | None:
    for m in re.finditer(
        r'(?s)(\s*<Attribute\s+uuid="[^"]*">.*?</Attribute>)',
        text,
    ):
        block = m.group(1)
        nm = re.search(r"<Name>([^<]+)</Name>", block)
        if nm and nm.group(1).strip() == attr_name:
            return block.strip()
    return None


def _extract_standard_attribute_outer_xml(text: str, attr_name: str) -> str | None:
    m = re.search(
        rf'(?s)(\s*<xr:StandardAttribute\s+name="{re.escape(attr_name)}".*?</xr:StandardAttribute>)',
        text,
    )
    return m.group(1).strip() if m else None


def _default_type_xml_for_attr_name(attr_name: str) -> str:
    if attr_name.lower().startswith("дата") or attr_name in {"Date", "Дата"}:
        return (
            "\t\t\t\t\t<Type>\n"
            "\t\t\t\t\t\t<v8:Type>xs:dateTime</v8:Type>\n"
            "\t\t\t\t\t\t<v8:DateQualifiers>\n"
            "\t\t\t\t\t\t\t<v8:DateFractions>Date</v8:DateFractions>\n"
            "\t\t\t\t\t\t</v8:DateQualifiers>\n"
            "\t\t\t\t\t</Type>"
        )
    if attr_name in {"Закрыт", "Аннулирован"} or attr_name.startswith("Это"):
        return "\t\t\t\t\t<Type>\n\t\t\t\t\t\t<v8:Type>xs:boolean</v8:Type>\n\t\t\t\t\t</Type>"
    return (
        "\t\t\t\t\t<Type>\n"
        "\t\t\t\t\t\t<v8:Type>xs:string</v8:Type>\n"
        "\t\t\t\t\t\t<v8:StringQualifiers>\n"
        "\t\t\t\t\t\t\t<v8:Length>100</v8:Length>\n"
        "\t\t\t\t\t\t\t<v8:AllowedLength>Variable</v8:AllowedLength>\n"
        "\t\t\t\t\t\t</v8:StringQualifiers>\n"
        "\t\t\t\t\t</Type>"
    )


def _type_inner_from_attribute_block(block: str) -> str | None:
    m = re.search(r"(?s)(<Type>.*?</Type>)", block)
    return m.group(1) if m else None


def _make_attribute_xml(*, name: str, type_xml: str, adopted: bool) -> str:
    import uuid as uuid_mod

    uid = str(uuid_mod.uuid4())
    type_block = type_xml if type_xml.strip().startswith("<Type>") else type_xml
    if not type_block.strip().startswith("<Type>"):
        type_block = _default_type_xml_for_attr_name(name)
    # нормализовать отступы Type
    if "\n" not in type_block.strip():
        type_block = f"\t\t\t\t\t{type_block.strip()}"
    belonging = (
        "\t\t\t\t\t<ObjectBelonging>Adopted</ObjectBelonging>\n" if adopted else ""
    )
    internal = "\t\t\t\t<InternalInfo/>\n" if adopted else ""
    return (
        f'\t\t\t<Attribute uuid="{uid}">\n'
        f"{internal}"
        f"\t\t\t\t<Properties>\n"
        f"{belonging}"
        f"\t\t\t\t\t<Name>{name}</Name>\n"
        f"\t\t\t\t\t<Comment/>\n"
        f"{type_block if type_block.startswith(chr(9)) else chr(9)*5 + type_block}\n"
        f"\t\t\t\t</Properties>\n"
        f"\t\t\t</Attribute>"
    )


def _insert_attribute_before_childobjects_end(text: str, attr_xml: str) -> str:
    # вставить перед </ChildObjects> верхнего уровня объекта
    idx = text.rfind("</ChildObjects>")
    if idx >= 0:
        return text[:idx] + attr_xml + "\n" + text[idx:]
    # Пустой самозакрывающийся ChildObjects у заглушек minimize.
    m = re.search(r"<ChildObjects\s*/>", text)
    if not m:
        return text
    body = attr_xml if attr_xml.endswith("\n") else attr_xml + "\n"
    return (
        text[: m.start()]
        + f"<ChildObjects>\n{body}\t\t</ChildObjects>"
        + text[m.end() :]
    )


def _ensure_standard_attribute(text: str, std_name: str, ref_texts: list[str]) -> str:
    if re.search(rf'<xr:StandardAttribute\s+name="{re.escape(std_name)}"', text):
        return text
    block = None
    for rt in ref_texts:
        block = _extract_standard_attribute_outer_xml(rt, std_name)
        if block:
            break
    if not block:
        # Версию формата — из MetaDataObject/@version (не <?xml version="1.0"?>).
        fmt = format_version_from_xml_head(text) or DEFAULT_DUMP_FORMAT_VERSION
        block = _std_attr_minimal(std_name, fmt)
    if "<StandardAttributes>" in text:
        return text.replace(
            "</StandardAttributes>",
            f"\n{block}\n\t\t\t</StandardAttributes>",
            1,
        )
    # вставить пустой блок StandardAttributes перед </Properties> первого объекта
    m = re.search(r"(</Properties>\s*<ChildObjects>)", text)
    if not m:
        return text
    insert = (
        f"\t\t\t<StandardAttributes>\n{block}\n\t\t\t</StandardAttributes>\n\t\t"
    )
    return text[: m.start()] + insert + text[m.start() :]


def enrich_metadata_xml_for_dynamic_list_fields(
    dst_xml: Path,
    needed_fields: set[str],
    reference_xml_paths: list[Path],
    *,
    md_tag: str = "",
) -> list[str]:
    """
    Добавляет недостающие Attribute для полей DynamicList.
    Не трогает каталог Forms.
    Для Adopted-объектов расширения: только Adopted Attribute; StandardAttributes не добавляются
    (они берутся из основной конфигурации после слияния).
    """
    if not dst_xml.is_file() or not needed_fields:
        return []
    try:
        text = dst_xml.read_text(encoding="utf-8-sig")
    except OSError:
        return []

    adopted = _xml_is_adopted_object(text)
    existing = _attribute_names_in_metadata_xml(text)
    allowed_std = _STANDARD_ATTRS_BY_MD_TAG.get(md_tag, frozenset())
    ref_texts: list[str] = []
    for rp in reference_xml_paths:
        if rp.is_file():
            try:
                ref_texts.append(rp.read_text(encoding="utf-8-sig"))
            except OSError:
                continue

    added: list[str] = []
    for field in sorted(needed_fields):
        if not field:
            continue
        if field in _DYNAMIC_LIST_PLATFORM_FIELDS:
            continue
        std_name = _QUERY_ALIAS_TO_STANDARD_ATTR.get(field)
        if std_name:
            if adopted:
                # Стандартные реквизиты Adopted — из основной КФ, не дублировать в расширении.
                continue
            if allowed_std and std_name not in allowed_std:
                continue
            if std_name in existing or field in existing:
                continue
            text = _ensure_standard_attribute(text, std_name, ref_texts)
            existing.add(std_name)
            added.append(f"std:{std_name}")
            continue

        if field in existing:
            continue

        src_block = None
        for rt in ref_texts:
            src_block = _extract_named_attribute_outer_xml(rt, field)
            if src_block:
                break

        if adopted:
            # Не синтезировать новые Adopted-реквизиты: только копировать уже Adopted из эталона расширения.
            src_adopted = None
            for rt in ref_texts:
                block = _extract_named_attribute_outer_xml(rt, field)
                if block and "ObjectBelonging>Adopted" in block:
                    src_adopted = block
                    break
            if not src_adopted:
                continue
            import uuid as uuid_mod

            attr_xml = re.sub(
                r'uuid="[^"]*"',
                f'uuid="{uuid_mod.uuid4()}"',
                src_adopted,
                count=1,
            )
            if not attr_xml.startswith("\t"):
                attr_xml = "\t\t\t" + attr_xml
        else:
            type_xml = (
                _type_inner_from_attribute_block(src_block)
                if src_block
                else _default_type_xml_for_attr_name(field)
            )
            if src_block:
                import uuid as uuid_mod

                attr_xml = re.sub(
                    r'uuid="[^"]*"',
                    f'uuid="{uuid_mod.uuid4()}"',
                    src_block,
                    count=1,
                )
                if not attr_xml.startswith("\t"):
                    attr_xml = "\t\t\t" + attr_xml
            else:
                attr_xml = _make_attribute_xml(
                    name=field, type_xml=type_xml or "", adopted=False
                )

        text = _insert_attribute_before_childobjects_end(text, attr_xml)
        if field in _attribute_names_in_metadata_xml(text):
            existing.add(field)
            added.append(field)
        else:
            # Вставка не удалась (нет ChildObjects) — не помечать как добавленное.
            continue

    if added:
        raw0 = dst_xml.read_bytes()
        enc_bom = raw0.startswith(b"\xef\xbb\xbf")
        data = text.encode("utf-8")
        if enc_bom:
            data = b"\xef\xbb\xbf" + data
        dst_xml.write_bytes(data)
    return added


def _strip_standard_attributes_from_adopted_xml(dst_xml: Path) -> bool:
    """Убирает ошибочно вставленный блок StandardAttributes у Adopted-объекта."""
    if not dst_xml.is_file():
        return False
    try:
        text = dst_xml.read_text(encoding="utf-8-sig")
    except OSError:
        return False
    if not _xml_is_adopted_object(text):
        return False
    if "<StandardAttributes>" not in text:
        return False
    new_text = re.sub(r"(?s)\s*<StandardAttributes>.*?</StandardAttributes>", "", text)
    if new_text == text:
        return False
    raw0 = dst_xml.read_bytes()
    data = new_text.encode("utf-8")
    if raw0.startswith(b"\xef\xbb\xbf"):
        data = b"\xef\xbb\xbf" + data
    dst_xml.write_bytes(data)
    return True


def _write_minimized_main_table_from_reference(
    *,
    ref_xml: Path,
    dst_xml: Path,
    needed_fields: set[str],
    overwrite: bool,
    allowed_document_type_names: set[str] | None = None,
) -> bool:
    """Записать урезанный MainTable из эталона (как для основной КФ)."""
    if not ref_xml.is_file():
        return False
    if not overwrite and dst_xml.is_file():
        return False
    try:
        raw = ref_xml.read_bytes()
    except OSError:
        return False
    body = _minimize_main_table_metadata_bytes(
        raw,
        needed_fields=needed_fields,
        allowed_document_type_names=allowed_document_type_names,
    )
    if body is None:
        return False
    dst_xml.parent.mkdir(parents=True, exist_ok=True)
    dst_xml.write_bytes(body)
    return True


def clear_register_records_for_main_table_docs(
    dump_root: Path,
    forms_root: Path,
) -> list[str]:
    """Очищает RegisterRecords у документов MainTable из форм (анти-каскад регистраторов)."""
    dump_root = dump_root.resolve()
    forms_root = forms_root.resolve()
    cleared: list[str] = []
    for tag, name in sorted(collect_dynamic_list_main_table_pairs(forms_root)):
        if tag != "Document":
            continue
        folder = MD_TAG_TO_FOLDER.get(tag)
        if not folder:
            continue
        xml_path = dump_root / folder / f"{name}.xml"
        if not xml_path.is_file():
            continue
        try:
            text = xml_path.read_text(encoding="utf-8-sig")
        except OSError:
            continue
        new_text = re.sub(
            r"(?s)\s*<RegisterRecords>.*?</RegisterRecords>",
            "\n\t\t\t<RegisterRecords/>",
            text,
        )
        if new_text == text and "<RegisterRecords/>" in text:
            continue
        if new_text == text:
            continue
        data = new_text.encode("utf-8")
        if not data.startswith(b"\xef\xbb\xbf"):
            data = b"\xef\xbb\xbf" + data
        xml_path.write_bytes(data)
        cleared.append(f"{folder}/{name}.xml")
    return cleared


def remove_orphan_register_stubs_not_in_reference(
    dump_root: Path,
    reference_root: Path,
) -> list[str]:
    """
    Удаляет регистры в выгрузке расширения, которых нет в эталоне расширения
    (типичный мусор после копирования RegisterRecords из основной КФ).
    """
    dump_root = dump_root.resolve()
    reference_root = reference_root.resolve()
    removed: list[str] = []
    for folder in (
        "AccumulationRegisters",
        "AccountingRegisters",
        "InformationRegisters",
    ):
        dump_dir = dump_root / folder
        ref_dir = reference_root / folder
        if not dump_dir.is_dir():
            continue
        ref_names = (
            {p.stem for p in ref_dir.glob("*.xml")} if ref_dir.is_dir() else set()
        )
        for fx in list(dump_dir.glob("*.xml")):
            if fx.stem in ref_names:
                continue
            try:
                fx.unlink()
                removed.append(f"{folder}/{fx.name}")
            except OSError:
                continue
            sub = dump_dir / fx.stem
            if sub.is_dir():
                shutil.rmtree(sub, ignore_errors=True)
    return removed


def pull_dynamic_list_main_table_bundles(
    dump_root: Path,
    reference_root: Path,
    *,
    overwrite: bool = True,
    skip_minimize_pairs: set[tuple[str, str]] | None = None,
    main_reference_root: Path | None = None,
    main_dump_root: Path | None = None,
) -> list[str]:
    """
    Копирует из эталона урезанные .xml объектов MainTable для DynamicList.

    Для расширения (main_reference_root + main_dump_root):
      — в основную выгрузку кладётся урезанный объект из эталона основной КФ (как при загрузке основной);
      — Adopted-объекты расширения не заменяются minimize; восстанавливаются из эталона расширения при порче;
      — лишние регистры (не из эталона расширения) удаляются.
    """
    dump_root = dump_root.resolve()
    reference_root = reference_root.resolve()
    if not dump_root.is_dir():
        raise FileNotFoundError(f"Каталог выгрузки не найден: {dump_root}")
    if not reference_root.is_dir():
        raise FileNotFoundError(f"Эталон не найден: {reference_root}")

    main_ref = main_reference_root.resolve() if main_reference_root else None
    main_dump = main_dump_root.resolve() if main_dump_root else None
    extension_mode = main_ref is not None and main_dump is not None

    field_needs = collect_dynamic_list_field_needs(dump_root)
    pairs = collect_dynamic_list_main_table_pairs(dump_root)
    allowed_document_types = {name for tag, name in pairs if tag == "Document"}
    skip: set[tuple[str, str]] = collect_full_bundle_object_pairs(dump_root)
    if skip_minimize_pairs:
        skip |= skip_minimize_pairs
    pulled: list[str] = []

    # Потребности MainTable из форм основной выгрузки — не затирать при доборе из расширения.
    main_field_needs: dict[tuple[str, str], set[str]] = {}
    if extension_mode and main_dump is not None and main_dump.is_dir():
        main_field_needs = collect_dynamic_list_field_needs(main_dump)

    # Документы с ТЧ в QueryText: восстановить полный объект, если выгрузка урезана.
    full_ref = main_ref if main_ref is not None else reference_root
    full_dst = main_dump if (extension_mode and main_dump is not None) else dump_root
    full_docs = collect_documents_needing_full_bundle_for_query(dump_root, full_ref)
    for doc_name in sorted(full_docs):
        skip.add(("Document", doc_name))
        dump_xml = full_dst / "Documents" / f"{doc_name}.xml"
        ref_xml = full_ref / "Documents" / f"{doc_name}.xml"
        if not ref_xml.is_file():
            continue
        missing_ts = (not dump_xml.is_file()) or dump_object_missing_tabular_sections_vs_reference(
            dump_xml, ref_xml
        )
        if not missing_ts:
            continue
        restored = restore_full_metadata_object_from_reference(
            dump_root=full_dst,
            reference_root=full_ref,
            tag="Document",
            name=doc_name,
        )
        if restored:
            print(
                f"pull-dynamic-list: полный Document.{doc_name} из эталона (ТЧ в QueryText)",
                file=sys.stderr,
            )
            pulled.extend(restored)

    for tag, name in sorted(pairs):
        folder = MD_TAG_TO_FOLDER.get(tag)
        if not folder:
            continue
        dst_xml = dump_root / folder / f"{name}.xml"
        dst_dir = dump_root / folder / name
        needed = set(field_needs.get((tag, name), set()))
        needed |= set(main_field_needs.get((tag, name), set()))

        for form_xml in dump_root.rglob("Form.xml"):
            try:
                ft = form_xml.read_text(encoding="utf-8", errors="replace")
            except OSError:
                continue
            if f"{tag}.{name}</MainTable>" not in ft:
                continue
            for qm in re.finditer(
                rf"(?:Справочник|Документ|Catalog|Document)\.{re.escape(name)}\.([А-Яа-яA-Za-z0-9_]+)",
                ft,
            ):
                needed.add(qm.group(1))

        ext_ref_xml = reference_root / folder / f"{name}.xml"
        main_ref_xml = (
            (main_ref / folder / f"{name}.xml") if main_ref is not None else None
        )

        # Как для основной КФ: урезанный MainTable из эталона основной — в выгрузку основной.
        # Наличие Forms/ у Adopted в расширении НЕ отменяет добор реквизитов в основную КФ
        # (иначе запросы расширения к основной таблице не видят нужные поля).
        # Полный документ с ТЧ (full_docs) minimize не затираем.
        if extension_mode and main_ref_xml is not None and main_ref_xml.is_file():
            main_dst = main_dump / folder / f"{name}.xml"
            skip_main_minimize = tag == "Document" and name in full_docs
            if main_dst.is_file():
                try:
                    needed |= _attribute_names_in_metadata_xml(
                        main_dst.read_text(encoding="utf-8", errors="replace")
                    )
                except OSError:
                    pass
            # DocumentRef: MainTable обеих выгрузок + однозначные типы нужных реквизитов.
            allowed_docs = set(allowed_document_types)
            if main_dump is not None:
                allowed_docs |= {
                    n
                    for t, n in collect_dynamic_list_main_table_pairs(main_dump)
                    if t == "Document"
                }
            try:
                ref_text = main_ref_xml.read_text(encoding="utf-8", errors="replace")
                for field in needed:
                    block = _extract_named_attribute_outer_xml(ref_text, field)
                    if not block:
                        continue
                    refs = re.findall(
                        r"<v8:Type>cfg:DocumentRef\.([^<]+)</v8:Type>", block
                    )
                    if len(refs) == 1:
                        allowed_docs.add(refs[0].strip())
            except OSError:
                pass
            allowed_docs |= set(full_docs)
            if (
                not skip_main_minimize
                and _write_minimized_main_table_from_reference(
                    ref_xml=main_ref_xml,
                    dst_xml=main_dst,
                    needed_fields=needed,
                    overwrite=True,
                    allowed_document_type_names=allowed_docs or None,
                )
            ):
                print(
                    f"pull-dynamic-list: main MainTable из эталона {tag}.{name}",
                    file=sys.stderr,
                )
                pulled.append(f"main:{folder}/{name}.xml")

        dst_adopted = dst_xml.is_file() and _xml_is_adopted_object(
            dst_xml.read_text(encoding="utf-8", errors="replace")
        )
        ref_adopted = ext_ref_xml.is_file() and _xml_is_adopted_object(
            ext_ref_xml.read_text(encoding="utf-8", errors="replace")
        )
        has_forms = dst_dir.is_dir() or (tag, name) in skip

        # Adopted / формы расширения — не затирать minimize из основной КФ.
        if dst_adopted or ref_adopted or has_forms:
            ref_obj_dir = reference_root / folder / name
            if ref_adopted and (not dst_xml.is_file() or not dst_adopted):
                dst_xml.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(ext_ref_xml, dst_xml)
                print(
                    f"pull-dynamic-list: восстановлен Adopted {tag}.{name} из эталона расширения",
                    file=sys.stderr,
                )
                pulled.append(str(dst_xml.relative_to(dump_root)) + "#restore")
                dst_adopted = True
            # Вместе с Adopted .xml нужны Forms/ и прочие дочерние файлы объекта.
            if (
                ref_adopted
                and ref_obj_dir.is_dir()
                and not dst_dir.is_dir()
            ):
                shutil.copytree(ref_obj_dir, dst_dir)
                print(
                    f"pull-dynamic-list: восстановлен каталог объекта {tag}.{name} из эталона расширения",
                    file=sys.stderr,
                )
                pulled.append(f"{folder}/{name}/#restore-dir")
                has_forms = True
            if dst_xml.is_file() and dst_adopted:
                if _strip_standard_attributes_from_adopted_xml(dst_xml):
                    print(
                        f"pull-dynamic-list: удалены StandardAttributes у Adopted {tag}.{name}",
                        file=sys.stderr,
                    )
            if not dst_xml.is_file():
                continue
            print(
                f"pull-dynamic-list: без минимизации {tag}.{name} — обогащение реквизитов DynamicList",
                file=sys.stderr,
            )
            ref_candidates = [p for p in (main_ref_xml, ext_ref_xml) if p and p.is_file()]
            added = enrich_metadata_xml_for_dynamic_list_fields(
                dst_xml, needed, ref_candidates, md_tag=tag
            )
            if added:
                print(
                    f"  + {tag}.{name}: {', '.join(added)}",
                    file=sys.stderr,
                )
                pulled.append(str(dst_xml.relative_to(dump_root)) + "#enrich")
            continue

        # Обычная заглушка MainTable в текущей выгрузке
        ref_xml = None
        if main_ref_xml is not None and main_ref_xml.is_file():
            ref_xml = main_ref_xml
        elif ext_ref_xml.is_file():
            ref_xml = ext_ref_xml
        if ref_xml is None:
            print(
                f"pull-dynamic-list: в эталоне нет {tag}.{name}",
                file=sys.stderr,
            )
            continue
        if dst_dir.is_dir():
            shutil.rmtree(dst_dir, ignore_errors=True)
        if _write_minimized_main_table_from_reference(
            ref_xml=ref_xml,
            dst_xml=dst_xml,
            needed_fields=needed,
            overwrite=overwrite,
            allowed_document_type_names=allowed_document_types if extension_mode else None,
        ):
            pulled.append(str(dst_xml.relative_to(dump_root)))

    if extension_mode:
        query_pulled = pull_manual_query_objects_into_main_dump(
            dump_root,
            main_ref,
            main_dump,
            skip_pairs=set(pairs) | skip,
        )
        pulled.extend(query_pulled)
        orphans = remove_orphan_register_stubs_not_in_reference(
            dump_root, reference_root
        )
        if orphans:
            print(
                f"pull-dynamic-list: удалены регистры вне эталона расширения: {len(orphans)}",
                file=sys.stderr,
            )
            for p in orphans:
                print(f"  -{p}", file=sys.stderr)
                pulled.append(f"-{p}")
    else:
        # Основная КФ: добор регистров/перечислений из QueryText форм фрагмента.
        query_pulled = pull_manual_query_objects_into_main_dump(
            dump_root,
            reference_root,
            dump_root,
            skip_pairs=set(pairs) | skip,
        )
        pulled.extend(query_pulled)

    removed_styles = _remove_platform_builtin_style_items(dump_root)
    pulled.extend(removed_styles)
    for sanitize_root in {dump_root, main_dump} if main_dump is not None else {dump_root}:
        if sanitize_root is None or not sanitize_root.is_dir():
            continue
        cleared = sanitize_missing_document_numerator_refs(sanitize_root)
        if cleared:
            print(
                f"pull-dynamic-list: очищен Numerator без файла нумератора: {len(cleared)}",
                file=sys.stderr,
            )
            pulled.extend(f"~{p}" for p in cleared)
    return pulled


def sanitize_missing_document_numerator_refs(dump_root: Path) -> list[str]:
    """Документы с <Numerator>DocumentNumerator.X</Numerator> без X.xml → <Numerator/>."""
    dump_root = dump_root.resolve()
    docs = dump_root / "Documents"
    if not docs.is_dir():
        return []
    cleared: list[str] = []
    for xml_path in docs.glob("*.xml"):
        try:
            text = xml_path.read_text(encoding="utf-8-sig")
        except OSError:
            continue
        nums = re.findall(
            r"<Numerator>\s*(DocumentNumerator\.([^<]+))\s*</Numerator>", text
        )
        if not nums:
            continue
        missing = False
        for _full, name in nums:
            if not (dump_root / "DocumentNumerators" / f"{name.strip()}.xml").is_file():
                missing = True
                break
        if not missing:
            continue
        new_text = re.sub(r"<Numerator>[^<]*</Numerator>", "<Numerator/>", text)
        if new_text == text:
            continue
        data = new_text.encode("utf-8")
        raw0 = xml_path.read_bytes()
        if raw0.startswith(b"\xef\xbb\xbf"):
            data = b"\xef\xbb\xbf" + data
        xml_path.write_bytes(data)
        cleared.append(f"Documents/{xml_path.name}")
    return cleared


def _remove_platform_builtin_style_items(dump_root: Path) -> list[str]:
    """Удаляет ошибочные заглушки StyleItem с именами элементов темы платформы."""
    folder = dump_root / "StyleItems"
    if not folder.is_dir():
        return []
    removed: list[str] = []
    for name in PLATFORM_BUILTIN_STYLE_ITEMS:
        xml_path = folder / f"{name}.xml"
        if xml_path.is_file():
            xml_path.unlink()
            removed.append(f"-StyleItems/{name}.xml")
        dir_path = folder / name
        if dir_path.is_dir():
            shutil.rmtree(dir_path, ignore_errors=True)
            removed.append(f"-StyleItems/{name}/")
    return removed


def main() -> int:
    parser = argparse.ArgumentParser(description="Metadata checks for 1C dump.")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_dep = sub.add_parser("check-dependencies", help="Check missing metadata references.")
    p_dep.add_argument("--dump-root", required=True)
    p_dep.add_argument(
        "--merge-child-keys-from",
        default="",
        help="Дополнительный корень выгрузки: объединить ChildObjects с основным (для проверки расширения).",
    )
    p_dep.add_argument("--strict", action="store_true")
    p_dep.add_argument("--count-only", action="store_true")

    p_child = sub.add_parser("check-child-objects", help="Check ChildObjects against form files.")
    p_child.add_argument("--dump-root", required=True)

    p_files = sub.add_parser(
        "check-object-files",
        help="Fail if a declared form/template is missing the file the configurator opens.",
    )
    p_files.add_argument("--dump-root", required=True)

    p_strip = sub.add_parser(
        "strip-missing-child-files",
        help="Remove Form/Template ChildObjects (and Default*Form) when the file is absent.",
    )
    p_strip.add_argument("--dump-root", required=True)

    p_dangle = sub.add_parser(
        "strip-dangling-form-refs",
        help="Clear ChoiceForm/Default*Form values pointing to a Form file that is not in the dump.",
    )
    p_dangle.add_argument("--dump-root", required=True)

    p_repair = sub.add_parser(
        "repair-incomplete-stubs",
        help="Replace empty EventSubscription/ScheduledJob/journal/BP/CVT stubs from reference or fix in place.",
    )
    p_repair.add_argument("--dump-root", required=True)
    p_repair.add_argument("--reference-root", default="")
    p_repair.add_argument(
        "--dump-format-version",
        default="",
        help=(
            "Экспериментально: целевой формат XML, скопированного из эталона. "
            "Пусто (по умолчанию) — не конвертировать, оставить формат эталона."
        ),
    )

    p_dl = sub.add_parser(
        "pull-dynamic-list-main-tables",
        help="Copy MainTable metadata objects for DynamicList form attributes from reference dump.",
    )
    p_dl.add_argument("--dump-root", required=True)
    p_dl.add_argument("--reference-root", required=True)
    p_dl.add_argument(
        "--main-reference-root",
        default="",
        help="Эталон основной КФ (для расширения: добор реквизитов Adopted из Конфигурация).",
    )
    p_dl.add_argument(
        "--main-dump-root",
        default="",
        help="Выгрузка основной КФ рядом с расширением — обогатить заглушки MainTable там же.",
    )
    p_dl.add_argument(
        "--no-overwrite",
        action="store_true",
        help="Не перезаписывать уже существующие объекты (по умолчанию — перезаписать заглушки).",
    )

    p_clr = sub.add_parser(
        "clear-register-records-for-main-tables",
        help="Очистить RegisterRecords у документов MainTable (формы из --forms-root) в --dump-root.",
    )
    p_clr.add_argument("--dump-root", required=True)
    p_clr.add_argument(
        "--forms-root",
        required=True,
        help="Каталог форм (обычно выгрузка расширения) для поиска MainTable.",
    )

    p_cfg = sub.add_parser(
        "rebuild-configuration-child-objects",
        help=(
            "Пересобрать ChildObjects в Configuration.xml строго по файлам на диске "
            "(изменённые объекты + заглушки). Properties/uuid/InternalInfo сохраняются."
        ),
    )
    p_cfg.add_argument("--dump-root", required=True)
    p_cfg.add_argument(
        "--dry-run",
        action="store_true",
        help="Только показать изменения, файл не перезаписывать.",
    )

    args = parser.parse_args()
    dump_root = Path(args.dump_root).resolve()
    if not dump_root.exists():
        print(f"Каталог не найден: {dump_root}", file=sys.stderr)
        return 2

    if args.cmd == "check-dependencies":
        cfg_file = dump_root / "Configuration.xml"
        if not cfg_file.is_file():
            print(
                "В корне каталога выгрузки отсутствует Configuration.xml — проверка зависимостей и "
                "/LoadConfigFromFiles из этого каталога невозможны.\n"
                f"Ожидался файл: {cfg_file}\n"
                "Создайте его, выполнив в каталоге репозитория: "
                "scripts\\Normalize-ConfigurationDump.ps1 -DumpRoot \"<каталог_выгрузки>\" "
                "(при необходимости с -EnsureDependencyStubs).",
                file=sys.stderr,
            )
            return 2
        child_keys = get_child_keys(dump_root)
        if getattr(args, "merge_child_keys_from", "").strip():
            merge_from = Path(args.merge_child_keys_from).resolve()
            if merge_from.is_dir():
                child_keys = child_keys | get_child_keys(merge_from)
        missing = collect_missing_dependencies(dump_root, child_keys)
        if args.count_only:
            print(len(missing))
            return 0
        if missing:
            print(
                "Проверка метаданных: в XML есть ссылки на объекты (cfg:* / xr:Ref / MDObjectRef / QueryText / "
                "style:color / Item FunctionalOption / OpenByValue / CommandName),\n"
                "для которых нет объекта в Configuration.xml.\n"
            )
            print("\n".join(missing))
            return 1 if args.strict else 0
        print("Проверка ссылок на метаданные: конфликтов с Configuration.xml не найдено.")
        return 0

    if args.cmd == "check-child-objects":
        warns = child_objects_warnings(dump_root)
        for w in warns:
            print(w)
        return 0

    if args.cmd == "check-object-files":
        gaps = missing_declared_object_files(dump_root)
        if gaps:
            print(
                "Проверка файлов объектов: конфигуратор откроет файл, которого нет. "
                "Заглушки его не создают.\n"
            )
            print("\n".join(gaps))
            return 1
        print("Проверка файлов объектов: файлы форм и макетов на месте.")
        return 0

    if args.cmd == "strip-missing-child-files":
        rows = strip_missing_form_and_template_child_objects(dump_root)
        for row in rows:
            print(row)
        print(f"Готово. Объектов с вырезанными Form/Template без файлов: {len(rows)}")
        return 0

    if args.cmd == "strip-dangling-form-refs":
        rows = strip_dangling_form_ref_elements(dump_root)
        for row in rows:
            print(row)
        print(f"Готово. Файлов с очищенными ссылками на отсутствующие формы: {len(rows)}")
        return 0

    if args.cmd == "repair-incomplete-stubs":
        ref = (
            Path(args.reference_root).resolve()
            if getattr(args, "reference_root", "").strip()
            else None
        )
        if ref is not None and not ref.is_dir():
            print(f"Эталон не найден: {ref}", file=sys.stderr)
            ref = None
        rows = repair_incomplete_fragment_metadata(
            dump_root,
            ref,
            dump_format_version=str(getattr(args, "dump_format_version", "") or ""),
        )
        for row in rows:
            print(row)
        print(f"Готово. Исправлено неполных заглушек: {len(rows)}")
        return 0

    if args.cmd == "rebuild-configuration-child-objects":
        changes = rebuild_configuration_child_objects(
            dump_root, dry_run=bool(getattr(args, "dry_run", False))
        )
        for row in changes:
            print(row)
        suffix = " (dry-run)" if getattr(args, "dry_run", False) else ""
        print(
            f"Готово. ChildObjects: добавлено/удалено строк: {len(changes)}{suffix}"
        )
        return 0

    if args.cmd == "pull-dynamic-list-main-tables":
        ref_root = Path(args.reference_root).resolve()
        main_ref = (
            Path(args.main_reference_root).resolve()
            if getattr(args, "main_reference_root", "").strip()
            else None
        )
        main_dump = (
            Path(args.main_dump_root).resolve()
            if getattr(args, "main_dump_root", "").strip()
            else None
        )
        try:
            pulled = pull_dynamic_list_main_table_bundles(
                dump_root,
                ref_root,
                overwrite=not args.no_overwrite,
                main_reference_root=main_ref,
                main_dump_root=main_dump,
            )
        except FileNotFoundError as e:
            print(str(e), file=sys.stderr)
            return 2
        pairs = collect_dynamic_list_main_table_pairs(dump_root)
        print(f"DynamicList MainTable: найдено привязок {len(pairs)}, скопировано путей: {len(pulled)}")
        for p in pulled:
            print(p)
        return 0

    if args.cmd == "clear-register-records-for-main-tables":
        forms_root = Path(args.forms_root).resolve()
        if not forms_root.is_dir():
            print(f"Каталог форм не найден: {forms_root}", file=sys.stderr)
            return 2
        cleared = clear_register_records_for_main_table_docs(dump_root, forms_root)
        print(f"RegisterRecords очищены у документов MainTable: {len(cleared)}")
        for p in cleared:
            print(p)
        return 0

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
