#!/usr/bin/env python3
"""
Сканирование выгрузки для каскада синтетических заглушек (Normalize-ConfigurationDump.ps1).

Дублирует логику Expand-MetadataReferencesInText + Enum.*.EnumValue.* + извлечение DataPath
в одном проходе по файлам (быстрее, чем цикл PowerShell + Get-ChildItem на каждый раунд).
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor
from pathlib import Path

from .metadata_checks import (
    PLATFORM_BUILTIN_STYLE_ITEMS,
    QUERY_PREFIX_TO_TAG,
    _MD_OBJECT_ROOT_TAGS,
    _pair_from_md_object_ref,
)

# Как $script:CfRefPrefixToMdTag в Normalize-ConfigurationDump.ps1
CFG_PREFIX_TO_TAG: dict[str, str] = {
    "DocumentRef": "Document",
    "CatalogRef": "Catalog",
    "EnumRef": "Enum",
    "ChartOfCharacteristicTypesRef": "ChartOfCharacteristicTypes",
    "ChartOfAccountsRef": "ChartOfAccounts",
    "ChartOfCalculationTypesRef": "ChartOfCalculationTypes",
    "ExchangePlanRef": "ExchangePlan",
    "BusinessProcessRef": "BusinessProcess",
    "TaskRef": "Task",
    "DocumentJournalRef": "DocumentJournal",
    "DataProcessorObject": "DataProcessor",
    "ReportObject": "Report",
    "CatalogObject": "Catalog",
    "DocumentObject": "Document",
    "InformationRegisterRecord": "InformationRegister",
    "AccumulationRegisterRecord": "AccumulationRegister",
    "AccountingRegisterRecord": "AccountingRegister",
    "CalculationRegisterRecord": "CalculationRegister",
}

_TYPE_SUFFIXES = (
    "Object",
    "Ref",
    "Selection",
    "List",
    "Manager",
    "Record",
    "RecordSet",
    "RecordKey",
    "RecordManager",
    "ExtDimensions",
)


def resolve_cfg_ref_prefix_to_md_tag(prefix: str) -> str | None:
    if not prefix or not prefix.strip():
        return None
    p = prefix.strip()
    if p in CFG_PREFIX_TO_TAG:
        return CFG_PREFIX_TO_TAG[p]
    if p in _MD_OBJECT_ROOT_TAGS:
        return p
    for suffix in _TYPE_SUFFIXES:
        if p.endswith(suffix) and len(p) > len(suffix):
            base = p[: -len(suffix)]
            if base in _MD_OBJECT_ROOT_TAGS:
                return base
    if p == "BusinessProcessRoutePointRef":
        return "BusinessProcess"
    if p in ("ConstantValueManager", "ConstantValueKey"):
        return "Constant"
    if p in ("FilterCriterionManager", "FilterCriterionList"):
        return "FilterCriterion"
    if p == "Characteristic":
        return "ChartOfCharacteristicTypes"
    if p == "RecalculationsManager":
        return "CalculationRegister"
    return None


def _add_pair(into: set[tuple[str, str]], md_tag: str, obj_name: str) -> None:
    if not md_tag or not obj_name or not obj_name.strip():
        return
    if md_tag not in _MD_OBJECT_ROOT_TAGS:
        return
    into.add((md_tag, obj_name.strip()))


_q_prefixes = "|".join(re.escape(k) for k in QUERY_PREFIX_TO_TAG.keys())
_RX_QUERY = re.compile(rf"(?<![\w])({_q_prefixes})\.([\wА-Яа-я]+)") if _q_prefixes else None

_RX_MAIN_TABLE = re.compile(r"<MainTable>\s*([^<]+?)\s*</MainTable>")
_RX_DYNAMIC_LIST_OPEN = re.compile(r'xsi:type\s*=\s*"DynamicList"', re.IGNORECASE)
_RX_QUERY_TEXT_IN_CHUNK = re.compile(r"<QueryText>(.*?)</QueryText>", re.DOTALL)
# cfg: — стандартный префикс; dNNpNN: — namespace-префикс current-config (напр. d5p1:EnumRef.Имя).
_RX_CFG = re.compile(r"(?:cfg|d\d+p\d+):(\w+)\.(\w+)")
_RX_MD_PATTERNS = (
    re.compile(r'xsi:type="xr:MDObjectRef">\s*([^<]+?)\s*<'),
    re.compile(r'<xr:Item[^>]*xsi:type="xr:MDObjectRef"[^>]*>\s*([^<]+?)\s*</xr:Item>'),
    re.compile(r'MDObjectRef">([^<]+)<'),
)
_RX_FROM = re.compile(r'from="([^"]+)"')
_RX_XR_REF = re.compile(r"<xr:Ref>\s*([^<]+?)\s*</xr:Ref>")
_RX_STYLE_COLOR = re.compile(
    r"<(?:BackColor|TextColor|TitleTextColor|BorderColor|LineColor|HyperlinkColor)>style:([^<]+)</"
)
_RX_STYLE_V8UI = re.compile(r'xsi:type="v8ui:Color">style:([^<]+)<')
_RX_FUNC_OPT = re.compile(r"<Item>\s*FunctionalOption\.([^<]+?)\s*</Item>")
_RX_OPEN_BY_VALUE = re.compile(
    r"<Command>\s*(InformationRegister|AccumulationRegister|AccountingRegister|CalculationRegister)"
    r"\.([^.]+)\.StandardCommand\.OpenByValue\.[^<]+\s*</Command>"
)
_RX_COMMAND_NAME = re.compile(r"<CommandName>\s*([^<]+?)\s*</CommandName>")
_RX_ENUM = re.compile(r"Enum\.(\w+)\.EnumValue\.(\w+)")
_RX_DATAPATH = re.compile(
    r"<DataPath[^>]*>([^<]+)</DataPath>|<xr:DataPath[^>]*>([^<]+)</xr:DataPath>"
)

_STYLE_NAME_OK = re.compile(r"^[\wА-Яа-яЁё]+$")

# Не разбирать гигантские куски XML целиком через DOTALL по всей выгрузке (минуты на файл).
_MAX_DYNAMIC_LIST_CHUNK = 4_000_000


def _expand_dynamic_list_query_texts(text: str, into: set[tuple[str, str]], depth: int) -> None:
    """Эквивалент первого цикла Expand-MetadataReferencesInText (DynamicList → QueryText), без DOTALL по всему файлу."""
    if depth > 48:
        return
    pos = 0
    while True:
        settings_start = text.find("<Settings", pos)
        if settings_start < 0:
            return
        tag_end = text.find(">", settings_start)
        if tag_end < 0:
            return
        open_tag = text[settings_start : tag_end + 1]
        pos = tag_end + 1
        if not _RX_DYNAMIC_LIST_OPEN.search(open_tag):
            continue
        close_rel = text.find("</Settings>", tag_end)
        if close_rel < 0:
            block_end = min(len(text), settings_start + _MAX_DYNAMIC_LIST_CHUNK)
            chunk = text[settings_start:block_end]
            for qm in _RX_QUERY_TEXT_IN_CHUNK.finditer(chunk):
                frag = qm.group(1) or ""
                if frag:
                    expand_metadata_references_in_text(frag, into, depth + 1)
            continue
        block_end = min(close_rel, settings_start + _MAX_DYNAMIC_LIST_CHUNK)
        chunk = text[settings_start:block_end]
        for qm in _RX_QUERY_TEXT_IN_CHUNK.finditer(chunk):
            frag = qm.group(1) or ""
            if frag:
                expand_metadata_references_in_text(frag, into, depth + 1)
        pos = close_rel + len("</Settings>")


def expand_metadata_references_in_text(text: str, into: set[tuple[str, str]], depth: int = 0) -> None:
    if depth > 48:
        return
    _expand_dynamic_list_query_texts(text, into, depth)

    for m in _RX_MAIN_TABLE.finditer(text):
        pair = _pair_from_md_object_ref(m.group(1).strip())
        if pair:
            into.add(pair)

    for m in _RX_CFG.finditer(text):
        tag = resolve_cfg_ref_prefix_to_md_tag(m.group(1))
        if tag:
            _add_pair(into, tag, m.group(2))

    for pat in _RX_MD_PATTERNS:
        for m in pat.finditer(text):
            pair = _pair_from_md_object_ref(m.group(1).strip())
            if pair:
                into.add(pair)

    for m in _RX_FROM.finditer(text):
        pair = _pair_from_md_object_ref(m.group(1).strip())
        if pair:
            into.add(pair)

    for m in _RX_XR_REF.finditer(text):
        v = (m.group(1) or "").strip()
        if v.startswith("StdPicture."):
            continue
        pair = _pair_from_md_object_ref(v)
        if pair:
            into.add(pair)

    if _RX_QUERY:
        for m in _RX_QUERY.finditer(text):
            qp, nm = m.group(1), m.group(2)
            md = QUERY_PREFIX_TO_TAG.get(qp)
            if md:
                _add_pair(into, md, nm)

    for m in _RX_STYLE_COLOR.finditer(text):
        nm = (m.group(1) or "").strip()
        if nm and nm not in PLATFORM_BUILTIN_STYLE_ITEMS and _STYLE_NAME_OK.match(nm):
            _add_pair(into, "StyleItem", nm)

    for m in _RX_STYLE_V8UI.finditer(text):
        nm = (m.group(1) or "").strip()
        if nm and nm not in PLATFORM_BUILTIN_STYLE_ITEMS and _STYLE_NAME_OK.match(nm):
            _add_pair(into, "StyleItem", nm)

    for m in _RX_FUNC_OPT.finditer(text):
        nm = (m.group(1) or "").strip()
        if nm and "." not in nm:
            _add_pair(into, "FunctionalOption", nm)

    for m in _RX_OPEN_BY_VALUE.finditer(text):
        reg_tag, reg_name = m.group(1), m.group(2).strip()
        if reg_name:
            _add_pair(into, reg_tag, reg_name)

    for m in _RX_COMMAND_NAME.finditer(text):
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
        if pair:
            into.add(pair)


def merge_datapaths(casefold_to_canonical: dict[str, str], text: str) -> None:
    for m in _RX_DATAPATH.finditer(text):
        s = (m.group(1) or m.group(2) or "").strip()
        if not s:
            continue
        k = s.casefold()
        if k not in casefold_to_canonical:
            casefold_to_canonical[k] = s


def load_seen_paths_lines(path: str) -> set[str]:
    if not path.strip():
        return set()
    p = Path(path)
    if not p.is_file():
        return set()
    return {ln.strip() for ln in p.read_text(encoding="utf-8").splitlines() if ln.strip()}


def _default_worker_count_processes() -> int:
    n = os.cpu_count() or 8
    return min(32, max(4, n * 2))


def _default_worker_count_threads() -> int:
    n = os.cpu_count() or 8
    return min(64, max(16, n * 4))


def _process_stub_file(fp: str) -> dict:
    """Дочерний процесс: один XML-файл (pickle — только модульные функции)."""
    try:
        txt = Path(fp).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return {"fp": fp, "ok": False}
    ref_pairs: set[tuple[str, str]] = set()
    expand_metadata_references_in_text(txt, ref_pairs)
    en: dict[str, set[str]] = {}
    for a, b in _RX_ENUM.findall(txt):
        en.setdefault(a, set()).add(b)
    dps: dict[str, str] = {}
    merge_datapaths(dps, txt)
    return {"fp": fp, "ok": True, "refs": ref_pairs, "enums": en, "dps": dps}


def _merge_scan_chunk(
    ref_pairs: set[tuple[str, str]],
    enum_to_vals: dict[str, set[str]],
    datapath_cf: dict[str, str],
    new_seen: list[str],
    chunk: dict,
) -> None:
    if not chunk.get("ok"):
        return
    new_seen.append(str(chunk["fp"]))
    ref_pairs.update(chunk["refs"])
    for k, vset in chunk["enums"].items():
        enum_to_vals.setdefault(k, set()).update(vset)
    for k, v in chunk["dps"].items():
        if k not in datapath_cf:
            datapath_cf[k] = v


def _collect_xml_paths_to_scan(dump_resolved: Path, seen_cf: set[str]) -> list[str]:
    root = str(dump_resolved.resolve())
    root_key = os.path.normcase(os.path.abspath(root))
    out: list[str] = []
    for dirpath, _dirnames, filenames in os.walk(root):
        for fn in filenames:
            if not fn.lower().endswith(".xml"):
                continue
            if fn == "Configuration.xml" and os.path.normcase(os.path.abspath(dirpath)) == root_key:
                continue
            full = str(Path(dirpath, fn).resolve())
            if full.casefold() in seen_cf:
                continue
            out.append(full)
    return out


def scan_incoming_batch(
    dump_root: Path,
    seen_paths: set[str],
    workers: int = 0,
    executor: str = "threads",
) -> dict:
    dump_resolved = dump_root.resolve()
    seen_cf = {s.casefold() for s in seen_paths}
    ref_pairs: set[tuple[str, str]] = set()
    enum_to_vals: dict[str, set[str]] = {}
    datapath_cf: dict[str, str] = {}
    new_seen: list[str] = []

    paths = _collect_xml_paths_to_scan(dump_resolved, seen_cf)
    use_proc = executor.strip().lower() in ("process", "processes", "proc", "fork")
    if use_proc:
        wn = workers if workers > 0 else _default_worker_count_processes()
    else:
        wn = workers if workers > 0 else _default_worker_count_threads()
    if len(paths) < 48:
        wn = 1

    if wn <= 1:
        for fp in paths:
            try:
                txt = Path(fp).read_text(encoding="utf-8", errors="replace")
            except OSError:
                continue
            seen_cf.add(fp.casefold())
            new_seen.append(fp)
            expand_metadata_references_in_text(txt, ref_pairs)
            for en, vn in _RX_ENUM.findall(txt):
                enum_to_vals.setdefault(en, set()).add(vn)
            merge_datapaths(datapath_cf, txt)
    else:
        chunksize = max(4, min(64, len(paths) // (wn * 6) or 1))
        pool_cls = ProcessPoolExecutor if use_proc else ThreadPoolExecutor
        with pool_cls(max_workers=wn) as ex:
            for chunk in ex.map(_process_stub_file, paths, chunksize=chunksize):
                if not chunk.get("ok"):
                    continue
                fp = str(chunk["fp"])
                seen_cf.add(fp.casefold())
                _merge_scan_chunk(ref_pairs, enum_to_vals, datapath_cf, new_seen, chunk)

    haystack_lines = [f"<DataPath>{v}</DataPath>" for v in sorted(datapath_cf.values())]
    haystack_append = ("\n".join(haystack_lines) + "\n") if haystack_lines else ""

    ref_keys = sorted(f"{t}|{n}" for t, n in ref_pairs)
    enum_values = {k: sorted(v) for k, v in sorted(enum_to_vals.items())}

    return {
        "ref_keys": ref_keys,
        "enum_values": enum_values,
        "haystack_append": haystack_append,
        "new_seen": new_seen,
    }


def main() -> int:
    if sys.platform == "win32":
        try:
            sys.stdout.reconfigure(encoding="utf-8")
            sys.stderr.reconfigure(encoding="utf-8")
        except Exception:
            pass

    ap = argparse.ArgumentParser(description="Stub dependency scan batch (for Normalize-ConfigurationDump).")
    ap.add_argument("--dump-root", required=True, help="Корень выгрузки (абсолютный или относительный путь).")
    ap.add_argument(
        "--seen-lines",
        default="",
        help="Файл: по одному полному пути XML на строку (UTF-8), уже обработанные файлы; пустой файл — ни одного.",
    )
    ap.add_argument("--out-json", required=True, help="Куда записать результат (UTF-8).")
    ap.add_argument(
        "--workers",
        type=int,
        default=0,
        help="Число воркеров (0 = авто: для threads min(64,max(16,cpu*4)), для processes min(32,max(4,cpu*2))).",
    )
    ap.add_argument(
        "--executor",
        choices=("threads", "processes"),
        default="threads",
        help="threads — по умолчанию (без spawn процессов на каждый запуск); processes — старый режим ProcessPoolExecutor.",
    )
    args = ap.parse_args()

    dump_root = Path(args.dump_root).resolve()
    if not dump_root.is_dir():
        print(f"Каталог не найден: {dump_root}", file=sys.stderr)
        return 2

    seen = load_seen_paths_lines(args.seen_lines or "")
    out = scan_incoming_batch(dump_root, seen, workers=args.workers, executor=args.executor)
    Path(args.out_json).write_text(json.dumps(out, ensure_ascii=False), encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
