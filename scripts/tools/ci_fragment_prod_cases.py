#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Кейсы с прода: фрагмент грузится без «файл не существует» и «неизвестный объект».

Покрывает правки инкрементальной загрузки, а не профиль формата целиком:
ChildObjects по файлам на диске, ввод по строке без явных StandardAttribute,
замена заглушки регистра эталоном, права ролей, типы Style/Bot/ExternalDataSource/
WebSocketClient и экспериментальную конвертацию формата, которая по умолчанию выключена.
"""
from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
PY_LIB = REPO / "scripts" / "lib" / "python"
GOLDEN = REPO / "testdata" / "golden" / "format"
NORMALIZE = REPO / "scripts" / "Normalize-ConfigurationDump.ps1"
DEFAULTS_PS1 = REPO / "scripts" / "lib" / "powershell" / "ConfigDump.Defaults.ps1"
SETTINGS_PS1 = REPO / "scripts" / "lib" / "powershell" / "ConfigDump.Settings.ps1"
PROCESS_HOST_PS1 = REPO / "scripts" / "lib" / "powershell" / "ConfigDump.ProcessHost.ps1"

sys.path.insert(0, str(PY_LIB))

from configdump.metadata_checks import (  # noqa: E402
    MD_TAG_TO_FOLDER,
    _CONFIG_CHILD_TAG_ORDER,
    _copy_object_xml_from_reference,
    _align_cht_predefined_with_plan_type,
    _is_synthetic_cht_stub,
    _is_synthetic_register_stub,
    _pair_from_md_object_ref,
    _repair_business_process_task,
    apply_fragment_designer_load_fixes,
    repair_incomplete_fragment_metadata,
    _repair_input_by_string_text,
    _repair_role_rights_for_fragment,
    rebuild_configuration_child_objects,
    missing_declared_object_files,
    strip_dangling_form_ref_elements,
    strip_missing_form_and_template_child_objects,
    repair_synthetic_register_stubs_from_reference,
)
from configdump.sync import (  # noqa: E402
    MD_TAG_TO_FOLDER as SYNC_MD_TAG_TO_FOLDER,
    UNSTUBBABLE_MD_TAGS,
)


def _write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def _assert_before(order: tuple[str, ...] | list[str], earlier: str, later: str) -> None:
    if order.index(earlier) >= order.index(later):
        raise AssertionError(f"{earlier} должен идти раньше {later}: {order}")


def _test_child_objects_from_disk() -> None:
    """Полный список источника без файлов даёт «Файл объекта не существует»."""
    with tempfile.TemporaryDirectory() as tmp:
        dump = Path(tmp)
        _write(
            dump / "Configuration.xml",
            """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.20">
	<Configuration uuid="11111111-1111-1111-1111-111111111111">
		<Properties><Name>Фрагмент</Name></Properties>
		<ChildObjects>
			<Catalog>НетФайла</Catalog>
			<Catalog>Есть</Catalog>
		</ChildObjects>
	</Configuration>
</MetaDataObject>
""",
        )
        _write(dump / "Catalogs" / "Есть.xml", "<MetaDataObject/>\n")
        _write(dump / "Styles" / "Стиль1.xml", "<MetaDataObject/>\n")
        _write(dump / "Bots" / "Бот1.xml", "<MetaDataObject/>\n")
        _write(dump / "ExternalDataSources" / "Источник1.xml", "<MetaDataObject/>\n")
        _write(dump / "WebSocketClients" / "Клиент1.xml", "<MetaDataObject/>\n")
        _write(
            dump / "Subsystems" / "Родитель" / "Subsystems" / "Дочерняя.xml",
            "<MetaDataObject/>\n",
        )
        changes = rebuild_configuration_child_objects(dump)
        text = (dump / "Configuration.xml").read_text(encoding="utf-8")
        if "НетФайла" in text or "Дочерняя" in text:
            raise AssertionError(text)
        for snippet in (
            "<Catalog>Есть</Catalog>",
            "<Style>Стиль1</Style>",
            "<Bot>Бот1</Bot>",
            "<ExternalDataSource>Источник1</ExternalDataSource>",
            "<WebSocketClient>Клиент1</WebSocketClient>",
            'uuid="11111111-1111-1111-1111-111111111111"',
            "<Name>Фрагмент</Name>",
        ):
            if snippet not in text:
                raise AssertionError(f"нет {snippet} в {text}")
        body = text[text.rfind("<ChildObjects>") : text.rfind("</ChildObjects>")]
        tags = [tag for tag in re.findall(r"<([A-Za-z]+)>", body) if tag != "ChildObjects"]
        if tags != ["Style", "WebSocketClient", "Bot", "Catalog", "ExternalDataSource"]:
            raise AssertionError(f"порядок ChildObjects {tags}, изменения {changes}")


def _test_input_by_string_without_standard_attribute_elements() -> None:
    """2.13–2.20 не пишут xr:StandardAttribute Code/Description, поля ввода остаются."""
    for ver in ("2.13", "2.20"):
        src = GOLDEN / ver / "cf-bare-objects" / "Catalogs" / "Справочник1.xml"
        text = src.read_text(encoding="utf-8")
        if 'name="Code"' in text or 'name="Description"' in text:
            raise AssertionError(f"{ver}: golden уже содержит явный StandardAttribute")
        repaired = _repair_input_by_string_text(text)
        if repaired != text:
            raise AssertionError(f"{ver}: ввод по строке не должен меняться")
        if "StandardAttribute.Code" not in repaired or "StandardAttribute.Description" not in repaired:
            raise AssertionError(f"{ver}: поля Code/Description выпали")
    dropped = _repair_input_by_string_text(
        "<CodeLength>0</CodeLength><DescriptionLength>0</DescriptionLength>"
        "<InputByString>"
        "<xr:Field>Catalog.X.StandardAttribute.Code</xr:Field>"
        "<xr:Field>Catalog.X.StandardAttribute.Description</xr:Field>"
        "<xr:Field>Catalog.X.Attribute.НетТакого</xr:Field>"
        "</InputByString>"
    )
    if "StandardAttribute.Code" in dropped or "StandardAttribute.Description" in dropped:
        raise AssertionError(dropped)
    if "Attribute.НетТакого" in dropped:
        raise AssertionError(dropped)


def _test_register_stub_replaced_from_reference() -> None:
    """Заглушка Ключ/Значение ломает AddressingDimension; эталон подставляет измерение."""
    reference = """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.20">
	<InformationRegister uuid="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa">
		<Properties><Name>ИсполнителиЗадач</Name></Properties>
		<ChildObjects>
			<Dimension uuid="bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb">
				<Properties><Name>Исполнитель</Name></Properties>
			</Dimension>
			<Resource uuid="cccccccc-cccc-cccc-cccc-cccccccccccc">
				<Properties><Name>Значение</Name></Properties>
			</Resource>
		</ChildObjects>
	</InformationRegister>
</MetaDataObject>
"""
    stub = reference.replace("<Name>Исполнитель</Name>", "<Name>Ключ</Name>")
    real = reference.replace(
        "<Name>Исполнитель</Name>",
        "<Name>Исполнитель</Name></Properties></Dimension>"
        '<Dimension uuid="dddddddd-dddd-dddd-dddd-dddddddddddd"><Properties><Name>Роль</Name>',
    )
    if not _is_synthetic_register_stub(stub) or _is_synthetic_register_stub(reference):
        raise AssertionError("детектор заглушки регистра")
    if _is_synthetic_register_stub(real):
        raise AssertionError("регистр с двумя измерениями не заглушка")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        ref = root / "ref"
        dump = root / "dump"
        _write(ref / "InformationRegisters" / "ИсполнителиЗадач.xml", reference)
        _write(dump / "InformationRegisters" / "ИсполнителиЗадач.xml", stub)
        _write(dump / "InformationRegisters" / "Настоящий.xml", real)
        done = repair_synthetic_register_stubs_from_reference(dump, ref)
        copied = (dump / "InformationRegisters" / "ИсполнителиЗадач.xml").read_bytes()
        src_bytes = (ref / "InformationRegisters" / "ИсполнителиЗадач.xml").read_bytes()
        if copied != src_bytes:
            raise AssertionError("без целевого формата эталон должен копироваться байт в байт")
        if (dump / "InformationRegisters" / "Настоящий.xml").read_text(encoding="utf-8") != real:
            raise AssertionError("настоящий регистр перезаписан")
        if done != ["эталон:InformationRegisters/ИсполнителиЗадач.xml"]:
            raise AssertionError(done)
        _write(dump / "InformationRegisters" / "ИсполнителиЗадач.xml", stub)
        done_fmt = repair_synthetic_register_stubs_from_reference(
            dump, ref, dump_format_version="2.13"
        )
        converted = (dump / "InformationRegisters" / "ИсполнителиЗадач.xml").read_text(
            encoding="utf-8-sig"
        )
        if 'version="2.13"' not in converted or "<Name>Исполнитель</Name>" not in converted:
            raise AssertionError(converted)
        if "Ключ" in converted:
            raise AssertionError(converted)
        if not done_fmt:
            raise AssertionError("замена с конвертацией в 2.13 не сработала")


def _test_cht_predefined_follows_fragment() -> None:
    """Тип плана и предопределённые элементы не ссылаются на объект вне среза."""
    with tempfile.TemporaryDirectory() as tmp:
        dump = Path(tmp)
        _write(
            dump / "Configuration.xml",
            """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.21"><Configuration uuid="11111111-1111-1111-1111-111111111111">
<Properties><Name>Фрагмент</Name></Properties><ChildObjects/></Configuration></MetaDataObject>
""",
        )
        _write(dump / "Catalogs" / "Есть.xml", "<MetaDataObject/>\n")
        _write(
            dump / "ChartsOfCharacteristicTypes" / "План.xml",
            """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.21"><ChartOfCharacteristicTypes uuid="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa">
<Properties><Name>План</Name>
<CharacteristicExtValues>Catalog.НетКаталога</CharacteristicExtValues>
<Type>
<v8:Type>cfg:CatalogRef.Есть</v8:Type>
<v8:Type>cfg:CatalogRef.НетТакого</v8:Type>
</Type>
</Properties></ChartOfCharacteristicTypes></MetaDataObject>
""",
        )
        _write(
            dump / "ChartsOfCharacteristicTypes" / "План" / "Ext" / "Predefined.xml",
            """<?xml version="1.0" encoding="UTF-8"?>
<PredefinedData version="2.21">
<Item id="bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"><Name>Элемент</Name>
<Type><v8:Type xmlns:d4p1="http://v8.1c.ru/8.1/data/enterprise/current-config">d4p1:CatalogRef.НетТакого</v8:Type></Type>
</Item></PredefinedData>
""",
        )
        _write(
            dump / "ChartsOfAccounts" / "Хозрасчетный.xml",
            "<ExtDimensionType>ChartOfCharacteristicTypes.План.Элемент</ExtDimensionType>\n",
        )
        _align_cht_predefined_with_plan_type(dump, None)
        chart = (dump / "ChartsOfCharacteristicTypes" / "План.xml").read_text(encoding="utf-8")
        pred = (
            dump / "ChartsOfCharacteristicTypes" / "План" / "Ext" / "Predefined.xml"
        ).read_text(encoding="utf-8")
        if "НетТакого" in chart or "НетТакого" in pred or "НетКаталога" in chart:
            raise AssertionError(chart + "\n" + pred)
        if "CatalogRef.Есть" not in chart or "xs:string" not in pred:
            raise AssertionError(chart + "\n" + pred)


def _test_cht_stub_is_string_only() -> None:
    stub = (
        "<Type><v8:Type>xs:string</v8:Type>"
        "<v8:StringQualifiers><v8:Length>10</v8:Length></v8:StringQualifiers></Type>"
    )
    if not _is_synthetic_cht_stub(stub):
        raise AssertionError("ПВХ только xs:string — заглушка")
    if _is_synthetic_cht_stub(stub + "<v8:Type>cfg:CatalogRef.Контрагенты</v8:Type>"):
        raise AssertionError("эталонный Type с cfg: не заглушка")
    if _is_synthetic_cht_stub(stub.replace("xs:string", "cfg:EmptyRef")):
        raise AssertionError("EmptyRef не заглушка")


def _test_role_rights_follow_fragment() -> None:
    """Configuration.<исходная КФ> и права отсутствующего отчёта роняют конфигуратор."""
    with tempfile.TemporaryDirectory() as tmp:
        dump = Path(tmp)
        _write(
            dump / "Configuration.xml",
            """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.20">
	<Configuration uuid="11111111-1111-1111-1111-111111111111">
		<Properties><Name>Фрагмент</Name></Properties>
		<ChildObjects/>
	</Configuration>
</MetaDataObject>
""",
        )
        _write(dump / "Catalogs" / "Есть.xml", "<MetaDataObject/>\n")
        _write(dump / "Subsystems" / "Родитель.xml", "<MetaDataObject/>\n")
        _write(
            dump / "Roles" / "Роль1" / "Ext" / "Rights.xml",
            """<Rights>
	<object><name>Configuration.ИсходнаяКФ</name></object>
	<object><name>Report.АсконРасшифровкаВоронкиПродаж</name></object>
	<object><name>Catalog.Есть</name></object>
	<object><name>Catalog.Есть.Attribute.ИНН</name><right><name>View</name><value>false</value></right></object>
	<object><name>Catalog.Есть.Command.Открыть</name></object>
	<object><name>Subsystem.Родитель</name></object>
	<object><name>Subsystem.Родитель.Subsystem.Дочерняя</name></object>
</Rights>
""",
        )
        done = _repair_role_rights_for_fragment(dump)
        text = (dump / "Roles" / "Роль1" / "Ext" / "Rights.xml").read_text(encoding="utf-8")
        if "Configuration.ИсходнаяКФ" in text or "АсконРасшифровкаВоронкиПродаж" in text:
            raise AssertionError(text)
        if "Дочерняя" in text:
            raise AssertionError(text)
        for snippet in (
            "Configuration.Фрагмент",
            "Catalog.Есть",
            "Catalog.Есть.Attribute.ИНН",
            "Catalog.Есть.Command.Открыть",
            "Subsystem.Родитель",
        ):
            if snippet not in text:
                raise AssertionError(f"нет {snippet} в {text}")
        if not done:
            raise AssertionError("права не записаны")


def _test_business_process_task_comes_from_reference() -> None:
    """Нет файла задачи — копия из эталона. Чужая задача фрагмента не подставляется."""
    bp = """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.20">
	<BusinessProcess uuid="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa">
		<Properties><Name>Процесс</Name><Task>Task.Задача1</Task></Properties>
	</BusinessProcess>
</MetaDataObject>
"""
    task = """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.20">
	<Task uuid="bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb">
		<Properties><Name>Задача1</Name></Properties>
	</Task>
</MetaDataObject>
"""
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        dump = root / "dump"
        ref = root / "ref"
        _write(
            dump / "Configuration.xml",
            """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.20">
	<Configuration uuid="11111111-1111-1111-1111-111111111111">
		<Properties><Name>Фрагмент</Name></Properties>
		<ChildObjects>
			<BusinessProcess>Процесс</BusinessProcess>
			<Task>Чужая</Task>
		</ChildObjects>
	</Configuration>
</MetaDataObject>
""",
        )
        _write(dump / "BusinessProcesses" / "Процесс.xml", bp)
        _write(dump / "Tasks" / "Чужая.xml", task.replace("Задача1", "Чужая"))
        _write(ref / "Tasks" / "Задача1.xml", task)
        bp_path = dump / "BusinessProcesses" / "Процесс.xml"
        raw0 = bp_path.read_bytes()
        done: list[str] = []
        status = _repair_business_process_task(
            dump, bp_path, bp, raw0, ref, done
        )
        if status != "ok":
            raise AssertionError(status)
        copied = (dump / "Tasks" / "Задача1.xml").read_bytes()
        if copied != (ref / "Tasks" / "Задача1.xml").read_bytes():
            raise AssertionError("задача должна копироваться байт в байт")
        if "Чужая" in bp_path.read_text(encoding="utf-8"):
            raise AssertionError("БП пересажен на чужую задачу")
        cfg = (dump / "Configuration.xml").read_text(encoding="utf-8")
        if "<Task>Задача1</Task>" not in cfg:
            raise AssertionError(cfg)
        missing = _repair_business_process_task(
            dump, bp_path, bp.replace("Задача1", "НетТакой"), raw0, ref, done
        )
        if missing != "missing":
            raise AssertionError(missing)


def _test_business_process_without_task_is_kept() -> None:
    """Пустой <Task/> в выгрузке 2.13–2.20 — валидный процесс, оба прохода его не удаляют."""
    bp = """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.13">
	<BusinessProcess uuid="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa">
		<Properties><Name>Процесс</Name><Task/></Properties>
	</BusinessProcess>
</MetaDataObject>
"""
    cfg = """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.13">
	<Configuration uuid="11111111-1111-1111-1111-111111111111">
		<Properties><Name>Фрагмент</Name></Properties>
		<ChildObjects>
			<BusinessProcess>Процесс</BusinessProcess>
		</ChildObjects>
	</Configuration>
</MetaDataObject>
"""
    named = bp.replace("<Task/>", "<Task>Task.НетТакой</Task>")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for folder, text, fn in (
            ("empty-repair", bp, repair_incomplete_fragment_metadata),
            ("empty-apply", bp, apply_fragment_designer_load_fixes),
        ):
            dump = root / folder
            _write(dump / "Configuration.xml", cfg)
            _write(dump / "BusinessProcesses" / "Процесс.xml", text)
            done = fn(dump, None)
            path = dump / "BusinessProcesses" / "Процесс.xml"
            if not path.is_file():
                raise AssertionError(f"{folder} удалил БП с пустым Task: {done}")
            if any(item.startswith("удалено:BusinessProcesses/") for item in done):
                raise AssertionError(f"{folder}: {done}")
        for folder, fn in (
            ("missing-repair", repair_incomplete_fragment_metadata),
            ("missing-apply", apply_fragment_designer_load_fixes),
        ):
            dump = root / folder
            _write(dump / "Configuration.xml", cfg)
            _write(dump / "BusinessProcesses" / "Процесс.xml", named)
            done = fn(dump, None)
            if (dump / "BusinessProcesses" / "Процесс.xml").is_file():
                raise AssertionError(f"{folder} оставил БП с несуществующей задачей: {done}")
            if "удалено:BusinessProcesses/Процесс.xml" not in done:
                raise AssertionError(f"{folder}: {done}")


def _test_reference_copy_skips_convert_without_target() -> None:
    src = (
        GOLDEN / "2.20" / "cf-bare-objects" / "Subsystems" / "Подсистема1.xml"
    ).read_bytes()
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        ref = root / "ref"
        _write(ref / "Subsystems" / "Подсистема1.xml", src.decode("utf-8"))
        # write_text may change newlines; use the bytes we will compare after copy of those bytes.
        raw = (ref / "Subsystems" / "Подсистема1.xml").read_bytes()
        dst = root / "dump" / "Subsystems" / "Подсистема1.xml"
        if not _copy_object_xml_from_reference(dst, ref, "Subsystems", "Подсистема1"):
            raise AssertionError("копия не удалась")
        if dst.read_bytes() != raw:
            raise AssertionError("без версии формата convert не должен переписывать файл")
        if not _copy_object_xml_from_reference(
            dst, ref, "Subsystems", "Подсистема1", dump_format_version="2.13"
        ):
            raise AssertionError("копия в 2.13 не удалась")
        converted = dst.read_text(encoding="utf-8-sig")
        if 'version="2.13"' not in converted or "UseOneCommand" in converted:
            raise AssertionError("2.20→2.13 должен снять UseOneCommand и штамп")


def _test_type_order_shared_with_powershell() -> None:
    folders = {
        "Style": "Styles",
        "Bot": "Bots",
        "ExternalDataSource": "ExternalDataSources",
        "WebSocketClient": "WebSocketClients",
    }
    for tag, folder in folders.items():
        if MD_TAG_TO_FOLDER.get(tag) != folder:
            raise AssertionError(f"Python карта: {tag} -> {MD_TAG_TO_FOLDER.get(tag)}")
        if tag not in _CONFIG_CHILD_TAG_ORDER:
            raise AssertionError(f"нет {tag} в порядке Python")
    for earlier, later in (
        ("StyleItem", "Style"),
        ("DefinedType", "Bot"),
        ("WSReference", "WebSocketClient"),
        ("ExternalDataSource", "IntegrationService"),
    ):
        _assert_before(_CONFIG_CHILD_TAG_ORDER, earlier, later)
    ps = NORMALIZE.read_text(encoding="utf-8")
    for tag, folder in folders.items():
        if f"'{tag}'" not in ps or f"'{folder}'" not in ps:
            raise AssertionError(f"Normalize.ps1 не знает {tag}/{folder}")
    match = re.search(r"\$script:ConfigChildTagOrder = @\((.*?)\)", ps, re.S)
    if not match:
        raise AssertionError("в Normalize.ps1 нет списка порядка ChildObjects")
    ps_order = re.findall(r"'([A-Za-z]+)'", match.group(1))
    if ps_order != list(_CONFIG_CHILD_TAG_ORDER):
        raise AssertionError(f"порядок PowerShell и Python разошёлся:\n{ps_order}\n{list(_CONFIG_CHILD_TAG_ORDER)}")
    if "foreach ($tag in $script:ConfigChildTagOrder)" not in ps:
        raise AssertionError("FolderOrder должен строиться из ConfigChildTagOrder")
    folder_order = [MD_TAG_TO_FOLDER[tag] for tag in ps_order]
    if folder_order[folder_order.index("StyleItems") + 1] != "Styles":
        raise AssertionError(folder_order)
    for earlier, later in (
        ("StyleItems", "Styles"),
        ("DefinedTypes", "Bots"),
        ("WSReferences", "WebSocketClients"),
        ("Tasks", "ExternalDataSources"),
    ):
        if folder_order.index(earlier) >= folder_order.index(later):
            raise AssertionError(f"{earlier} должен идти раньше {later}")
    for tag, folder in folders.items():
        if SYNC_MD_TAG_TO_FOLDER.get(tag) != folder:
            raise AssertionError(f"sync.py не знает {tag}")
        if tag not in UNSTUBBABLE_MD_TAGS:
            raise AssertionError(f"{tag} должен копироваться из git, а не заглушкой")
        if _pair_from_md_object_ref(f"{tag}.Имя1") != (tag, "Имя1"):
            raise AssertionError(f"MDObjectRef не разбирает {tag}")


def _resolve_powershell() -> str:
    for name in ("pwsh", "pwsh.exe", "powershell.exe", "powershell"):
        found = shutil.which(name)
        if found:
            return found
    windir = os.environ.get("SystemRoot") or os.environ.get("WINDIR")
    if windir:
        candidate = Path(windir) / "System32" / "WindowsPowerShell" / "v1.0" / "powershell.exe"
        if candidate.is_file():
            return str(candidate)
    raise AssertionError("нужен pwsh или powershell.exe для проверки настройки по умолчанию")


def _test_nested_form_is_kept() -> None:
    """В 2.20 форма — это Forms/<Имя>/Ext/Form.xml. Ссылку <Form> и DefaultForm вырезать нельзя."""
    with tempfile.TemporaryDirectory() as tmp:
        dump = Path(tmp)
        _write(
            dump / "DataProcessors" / "Обработка.xml",
            """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.20">
	<DataProcessor uuid="22222222-2222-2222-2222-222222222222">
		<Properties>
			<Name>Обработка</Name>
			<DefaultForm>DataProcessor.Обработка.Form.Форма</DefaultForm>
		</Properties>
		<ChildObjects>
			<Form>Форма</Form>
			<Form>НетФайла</Form>
		</ChildObjects>
	</DataProcessor>
</MetaDataObject>
""",
        )
        _write(
            dump / "DataProcessors" / "Обработка" / "Forms" / "Форма" / "Ext" / "Form.xml",
            '<?xml version="1.0" encoding="UTF-8"?><Form version="2.20"/>',
        )
        rows = strip_missing_form_and_template_child_objects(dump)
        flat = dump / "DataProcessors" / "Обработка" / "Forms" / "Форма.xml"
        if flat.exists():
            raise AssertionError("плоский Forms/Форма.xml для 2.20 дописывать не нужно")
        text = (dump / "DataProcessors" / "Обработка.xml").read_text(encoding="utf-8")
        if "<Form>Форма</Form>" not in text:
            raise AssertionError(f"вложенная форма вырезана: {rows}\n{text}")
        if "<Form>НетФайла</Form>" in text:
            raise AssertionError("форма без файлов должна быть вырезана")
        if "<DefaultForm>DataProcessor.Обработка.Form.Форма</DefaultForm>" not in text:
            raise AssertionError(text)
        dangling = strip_dangling_form_ref_elements(dump)
        text = (dump / "DataProcessors" / "Обработка.xml").read_text(encoding="utf-8")
        if "<DefaultForm/>" in text or "DefaultForm" not in text:
            raise AssertionError(f"DefaultForm снят: {dangling}\n{text}")


def _test_object_file_preflight_stops_before_stubs() -> None:
    """Макет без Forms/<Имя>.xml конфигуратор не откроет. Это видно до заглушек."""
    with tempfile.TemporaryDirectory() as tmp:
        dump = Path(tmp)
        _write(
            dump / "Catalogs" / "Справочник.xml",
            """<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject version="2.20">
	<Catalog uuid="33333333-3333-3333-3333-333333333333">
		<ChildObjects>
			<Form>ФормаЭлемента</Form>
			<Form>НетФайла</Form>
			<Template>Макет</Template>
		</ChildObjects>
	</Catalog>
</MetaDataObject>
""",
        )
        _write(
            dump / "Catalogs" / "Справочник" / "Forms" / "ФормаЭлемента" / "Ext" / "Form.xml",
            '<?xml version="1.0" encoding="UTF-8"?><Form version="2.20"/>',
        )
        _write(
            dump / "Catalogs" / "Справочник" / "Templates" / "Макет.xml",
            '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject version="2.20"><TemplateType>TextDocument</TemplateType></MetaDataObject>',
        )
        _write(
            dump / "Catalogs" / "Справочник" / "Templates" / "ТолькоКаталог" / "Ext" / "Template.txt",
            "text",
        )
        text_xml = (dump / "Catalogs" / "Справочник.xml").read_text(encoding="utf-8")
        text_xml = text_xml.replace(
            "<Template>Макет</Template>",
            "<Template>Макет</Template>\n\t\t\t<Template>ТолькоКаталог</Template>",
        )
        (dump / "Catalogs" / "Справочник.xml").write_text(text_xml, encoding="utf-8")
        gaps = missing_declared_object_files(dump)
        text = "\n".join(gaps)
        if "Catalogs/Справочник/Forms/ФормаЭлемента.xml" not in text:
            raise AssertionError(text)
        if "Catalogs/Справочник/Templates/ТолькоКаталог.xml" not in text:
            raise AssertionError(text)
        if "Макет" in text or "НетФайла" in text:
            raise AssertionError(f"описание без макета и пустая ссылка не ошибка: {text}")
        _write(
            dump / "Catalogs" / "Справочник" / "Forms" / "ФормаЭлемента.xml",
            '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject version="2.20"/>',
        )
        _write(
            dump / "Catalogs" / "Справочник" / "Templates" / "ТолькоКаталог.xml",
            '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject version="2.20"/>',
        )
        gaps = missing_declared_object_files(dump)
        if gaps:
            raise AssertionError("\n".join(gaps))


def _test_convert_dump_format_defaults_off() -> None:
    script = (
        "$ErrorActionPreference = 'Stop'\n"
        f". '{DEFAULTS_PS1}'\n"
        f". '{SETTINGS_PS1}'\n"
        "$s = Get-ConfigDumpDefaultSettings\n"
        "if ($s.ConvertDumpFormat -ne $false) { throw 'ConvertDumpFormat default is not false' }\n"
        "$names = @(Get-ConfigDumpSettingDefinitions | ForEach-Object { $_.Name })\n"
        "if ($names -notcontains 'ConvertDumpFormat') { throw 'settings UI missing ConvertDumpFormat' }\n"
        f". '{PROCESS_HOST_PS1}'\n"
        "$falseArgs = New-ConfigDumpPowerShellFileArgumentList -ScriptPath 'Load-ConfigurationFromFiles.ps1' -BoundParameters @{ ConvertDumpFormat = $false } -SwitchNames @('ConvertDumpFormat')\n"
        "if ($falseArgs -contains '-File') { throw 'launcher still uses -File' }\n"
        "if ($falseArgs -notcontains '-Command') { throw 'launcher must use -Command' }\n"
        "$falseCmd = [string]($falseArgs | Select-Object -Last 1)\n"
        "if ($falseCmd -notlike '*-ConvertDumpFormat:$false*') { throw ('unchecked switch: ' + $falseCmd) }\n"
        "$trueArgs = New-ConfigDumpPowerShellFileArgumentList -ScriptPath 'Load-ConfigurationFromFiles.ps1' -BoundParameters @{ ConvertDumpFormat = $true } -SwitchNames @('ConvertDumpFormat')\n"
        "$trueCmd = [string]($trueArgs | Select-Object -Last 1)\n"
        "if ($trueCmd -notmatch '(^| )-ConvertDumpFormat( |$)') { throw ('checked switch missing: ' + $trueCmd) }\n"
        "if ($trueCmd -like '*-ConvertDumpFormat:$false*') { throw ('checked switch passed as false: ' + $trueCmd) }\n"
        "Write-Output 'ok'\n"
    )
    exe = _resolve_powershell()
    proc = subprocess.run(
        [exe, "-NoProfile", "-Command", script],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if proc.returncode != 0 or "ok" not in (proc.stdout or ""):
        raise AssertionError(
            f"ConvertDumpFormat default: code={proc.returncode}\n{proc.stdout}\n{proc.stderr}"
        )


def main() -> None:
    _test_child_objects_from_disk()
    _test_input_by_string_without_standard_attribute_elements()
    _test_register_stub_replaced_from_reference()
    _test_cht_predefined_follows_fragment()
    _test_cht_stub_is_string_only()
    _test_role_rights_follow_fragment()
    _test_business_process_task_comes_from_reference()
    _test_business_process_without_task_is_kept()
    _test_reference_copy_skips_convert_without_target()
    _test_type_order_shared_with_powershell()
    _test_nested_form_is_kept()
    _test_object_file_preflight_stops_before_stubs()
    _test_convert_dump_format_defaults_off()
    print("ci_fragment_prod_cases: PASS")


if __name__ == "__main__":
    main()
