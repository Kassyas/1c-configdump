# -*- coding: utf-8 -*-
"""
Синхронизация выгрузки 1С в каталог назначения (DestRoot) из git.

Режим incremental (по умолчанию):
  - Берёт список файлов из указанного коммита (git diff-tree …) или при --source working-tree —
    незафиксированные изменения относительно HEAD: отслеживаемые (git diff --name-only HEAD)
    и новые файлы на диске (git ls-files --others --exclude-standard), копирование с диска.
  - Перед копированием очищает содержимое (не сами каталоги) корней выгрузки
    (--main-root / --extension-root) в DestRoot, если они есть.
  - Для путей под этими корнями вычисляет «объект метаданных» и копирует целиком:
      <Root>/<TypeFolder>/<Name>.xml и всё дерево <Root>/<TypeFolder>/<Name>/
    Исключение — Subsystems: XML собирается patch’ем по diff (только добавленные узлы
    Content/ChildObjects), без копирования всего дерева подсистемы и соседних детей.
  - Иерархия относительно корня выгрузки сохраняется при распаковке в DestRoot.
    После очистки корней на диске окажутся только объекты из списка изменений — для полной
    выгрузки используйте full_tree.
  - По умолчанию затем pull-deps: сначала из git/repository объекты MainTable для DynamicList в формах
    (Catalog/Document/… — урезанные .xml для зависимостей; объекты, скопированные целиком в этом sync,
    и объекты с каталогом <Type>/<Name>/ в выгрузке не минимизируются);
    затем синтетические заглушки (-DependencyStubsOnly, с -ReferenceConfigurationRoot
    из репозитория для копирования TabularSection в заглушки Document), затем из git
    только типы без алгоритма заглушки (см. UNSTUBBABLE_MD_TAGS в configdump.sync).
    Опция --deps-git-fallback добирает из git и объекты заглушиваемых типов, если ссылка всё ещё «висячая».
    Такие случаи дописываются в <Dest>/pull-deps-git-fallback.log (доработать сканеры/заглушки).
    Отключить весь этап: --no-pull-deps. При фрагменте пересоберите Configuration.xml при необходимости.
  - Manifest (sync-manifest.json в DestRoot): при каждом инкрементном sync дополняется списком
    скопированных объектов. Если git diff пуст (откат правок к HEAD), объекты из manifest
    перекопируются из репозитория без очистки всей выгрузки — откат попадает в DestRoot.
    Отключить: --no-sync-manifest.

Режим full_tree:
  - Перед копированием очищает содержимое корней выгрузки в DestRoot
    (сами каталоги не удаляет; прочие файлы и папки в DestRoot не трогает), затем
    полностью выкладывает основную КФ и (если есть в источнике) расширение
    из коммита (git archive) или с диска (--source working-tree).

Запуск: см. Sync-ConfigDump.ps1 или
  python sync_configdump.py --mode incremental --dest <DestRoot> --repo <RepoRoot>
"""
from __future__ import annotations

import argparse
from typing import Optional
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
from datetime import datetime, timezone
from pathlib import Path

from .layout import (
    SCRIPTS_DIR as _SCRIPTS_DIR,
    DEFAULT_DUMP_FORMAT_VERSION,
    DEFAULT_MAIN_CONFIG_ROOT,
    DEFAULT_EXTENSION_ROOT,
    detect_dump_format_version,
)

# Журнал аварийного добора (--deps-git-fallback) для типов со штатной синтетической заглушкой
PULL_DEPS_GIT_FALLBACK_LOG = "pull-deps-git-fallback.log"
SYNC_MANIFEST_FILE = "sync-manifest.json"
SYNC_MANIFEST_VERSION = 1


def _git_argv(repo: Path, *args: str) -> list[str]:
    """
    Общий вызов git: -c подавляет предупреждения о переводе строк в рабочей копии (LF/CRLF)
    при операциях только для чтения.
    """
    return [
        "git",
        "-c",
        "core.autocrlf=false",
        "-c",
        "core.safecrlf=false",
        "-C",
        str(repo),
        *args,
    ]


# Каталоги типовых объектов в иерархической выгрузке (как в Normalize-ConfigurationDump.ps1)
TYPE_FOLDERS = frozenset(
    {
        "AccountingRegisters",
        "AccumulationRegisters",
        "BusinessProcesses",
        "CalculationRegisters",
        "Catalogs",
        "ChartsOfAccounts",
        "ChartsOfCalculationTypes",
        "ChartsOfCharacteristicTypes",
        "CommandGroups",
        "CommonAttributes",
        "CommonCommands",
        "CommonForms",
        "CommonModules",
        "CommonPictures",
        "CommonTemplates",
        "Constants",
        "DataProcessors",
        "DefinedTypes",
        "DocumentJournals",
        "DocumentNumerators",
        "Documents",
        "Enums",
        "EventSubscriptions",
        "ExchangePlans",
        "FilterCriteria",
        "FunctionalOptions",
        "FunctionalOptionsParameters",
        "HTTPServices",
        "InformationRegisters",
        "IntegrationServices",
        "Languages",
        "Reports",
        "Roles",
        "ScheduledJobs",
        "Sequences",
        "SessionParameters",
        "SettingsStorages",
        "StyleItems",
        "Subsystems",
        "Tasks",
        "WebServices",
        "WSReferences",
        "XDTOPackages",
    }
)

MAIN_CONFIG_ROOT = DEFAULT_MAIN_CONFIG_ROOT
EXTENSION_ROOT = DEFAULT_EXTENSION_ROOT
CONFIG_ROOTS: tuple[str, ...] = (MAIN_CONFIG_ROOT, EXTENSION_ROOT)

# Имя одного сегмента каталога (корень выгрузки / сегмент manifest): без .., разделителей, дисков.
_SAFE_PATH_SEGMENT_RE = re.compile(r"^[^\\/:*?\"<>|\x00]+$")


def _validate_path_segment(name: str, *, what: str) -> str:
    """Один безопасный сегмент пути (не `.`/`..`, без `/` `\\` `:`)."""
    n = (name or "").strip()
    if not n:
        raise SystemExit(f"{what}: пустое имя сегмента пути.")
    if n in (".", "..") or not _SAFE_PATH_SEGMENT_RE.match(n):
        raise SystemExit(
            f"{what}: недопустимое имя «{name}» "
            "(ожидается одно имя каталога без .., / и \\)."
        )
    return n


def _validate_dump_root_name(name: str, *, what: str, allow_empty: bool = False) -> str:
    n = (name or "").strip()
    if not n:
        if allow_empty:
            return ""
        raise SystemExit(f"{what}: пустое имя корня выгрузки.")
    return _validate_path_segment(n, what=what)


def _normalize_git_rev(rev: str) -> str:
    """Запретить tree-ish, похожий на git-флаг (инъекция в archive/diff-tree)."""
    r = (rev or "").strip()
    if not r:
        raise SystemExit("Пустой идентификатор коммита (--commit).")
    if r.startswith("-"):
        raise SystemExit(
            f"Недопустимый --commit «{rev}»: значение не должно начинаться с «-»."
        )
    if "\x00" in r:
        raise SystemExit("Недопустимый --commit: нулевой байт.")
    return r


def _safe_rel_parts(rel_posix: str, *, what: str = "путь в DestRoot") -> list[str]:
    """Разбить относительный путь на сегменты; отклонить `..` и пустые/опасные имена."""
    parts = [p for p in rel_posix.replace("\\", "/").split("/") if p and p != "."]
    if not parts:
        raise SystemExit(f"{what}: пустой относительный путь.")
    if any(p == ".." for p in parts):
        raise SystemExit(f"{what}: «..» запрещён ({rel_posix}).")
    return [_validate_path_segment(p, what=what) for p in parts]


def _path_is_under(root: Path, candidate: Path) -> bool:
    try:
        root_r = root.resolve()
        cand_r = candidate.resolve(strict=False)
    except OSError:
        return False
    try:
        cand_r.relative_to(root_r)
        return True
    except ValueError:
        return False


def configure_roots(main_root: str, extension_root: str) -> tuple[str, ...]:
    """Задать имена корневых каталогов выгрузки для текущего запуска sync."""
    global MAIN_CONFIG_ROOT, EXTENSION_ROOT, CONFIG_ROOTS
    main = _validate_dump_root_name(
        (main_root or "").strip() or DEFAULT_MAIN_CONFIG_ROOT,
        what="--main-root",
    )
    ext = _validate_dump_root_name(
        extension_root or "",
        what="--extension-root",
        allow_empty=True,
    )
    MAIN_CONFIG_ROOT = main
    EXTENSION_ROOT = ext
    roots: list[str] = [main]
    if ext and ext != main:
        roots.append(ext)
    CONFIG_ROOTS = tuple(roots)
    return CONFIG_ROOTS

# Имя типа в Configuration / MDObjectRef → каталог выгрузки (как в Normalize-ConfigurationDump.ps1)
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

# Ключи карты типов. У кого нет заглушки — UNSTUBBABLE_MD_TAGS, их pull-deps берёт из git.
STUB_SYNTHETIC_MD_TAGS: frozenset[str] = frozenset(MD_TAG_TO_FOLDER.keys())

# Для этих типов нет пригодной синтетической заглушки: pull-deps копирует объект из репозитория.
UNSTUBBABLE_MD_TAGS: frozenset[str] = frozenset(
    {
        "Bot",
        "ExternalDataSource",
        "Style",
        "WebSocketClient",
    }
)


def _md_tag_prefers_synthetic(md_tag: str) -> bool:
    return md_tag in STUB_SYNTHETIC_MD_TAGS and md_tag not in UNSTUBBABLE_MD_TAGS


def _git_exists(repo: Path, commit: str, path: str) -> bool:
    rev = _normalize_git_rev(commit)
    p = subprocess.run(
        _git_argv(repo, "rev-parse", "--verify", f"{rev}:{path}"),
        capture_output=True,
    )
    return p.returncode == 0


def _worktree_path_exists(repo: Path, path_posix: str) -> bool:
    p = repo / path_posix.replace("\\", "/")
    return p.is_file() or p.is_dir()


def _path_exists_in_source(
    repo: Path, path_posix: str, *, commit: str, worktree: bool
) -> bool:
    norm = path_posix.replace("\\", "/")
    if worktree:
        return _worktree_path_exists(repo, norm)
    return _git_exists(repo, commit, norm)


def _path_under_config_roots(rel_path: str) -> bool:
    p = rel_path.replace("\\", "/").strip()
    if not p:
        return False
    return p.split("/", 1)[0] in CONFIG_ROOTS


def _changed_paths_tracked_worktree(repo: Path) -> list[str]:
    """Отслеживаемые файлы: рабочая копия и индекс относительно HEAD."""
    out = subprocess.check_output(
        _git_argv(repo, "diff", "--name-only", "HEAD"),
        text=True,
        encoding="utf-8",
        errors="replace",
        stderr=subprocess.DEVNULL,
    )
    return [
        ln.strip().replace("\\", "/")
        for ln in out.splitlines()
        if ln.strip() and _path_under_config_roots(ln)
    ]


def _changed_paths_untracked_worktree(repo: Path) -> list[str]:
    """Новые файлы на диске, ещё не в git (untracked), с учётом .gitignore."""
    out = subprocess.check_output(
        _git_argv(repo, "ls-files", "--others", "--exclude-standard"),
        text=True,
        encoding="utf-8",
        errors="replace",
        stderr=subprocess.DEVNULL,
    )
    return [
        ln.strip().replace("\\", "/")
        for ln in out.splitlines()
        if ln.strip() and _path_under_config_roots(ln)
    ]


def _changed_paths_worktree(repo: Path) -> list[str]:
    """Все локальные изменения под корнями выгрузки: diff HEAD + untracked."""
    seen: set[str] = set()
    ordered: list[str] = []
    for ln in _changed_paths_tracked_worktree(repo) + _changed_paths_untracked_worktree(
        repo
    ):
        if ln not in seen:
            seen.add(ln)
            ordered.append(ln)
    return ordered


def _changed_paths(repo: Path, commit: str) -> list[str]:
    rev = _normalize_git_rev(commit)
    out = subprocess.check_output(
        _git_argv(
            repo,
            "diff-tree",
            "--no-commit-id",
            "--name-only",
            "-r",
            rev,
        ),
        text=True,
        encoding="utf-8",
        errors="replace",
        stderr=subprocess.DEVNULL,
    )
    return [ln.strip() for ln in out.splitlines() if ln.strip()]


def _is_subsystem_descriptor_path(rel_posix: str) -> bool:
    """Дескриптор подсистемы: .../Subsystems/<Name>.xml на любом уровне вложенности."""
    p = rel_posix.replace("\\", "/")
    if not p.endswith(".xml"):
        return False
    parts = p.split("/")
    if len(parts) < 3 or parts[0] not in CONFIG_ROOTS or parts[1] != "Subsystems":
        return False
    return parts[-2] == "Subsystems"


def _parse_subsystem_chain(rel_posix: str) -> Optional[tuple[str, list[str]]]:
    """
    Цепочка имён подсистемы для пути выгрузки.
    Возвращает (cfg_root, [Top, Nested, ...]) или None.
    """
    p = rel_posix.replace("\\", "/")
    parts = p.split("/")
    if len(parts) < 3 or parts[0] not in CONFIG_ROOTS or parts[1] != "Subsystems":
        return None
    cfg_root = parts[0]
    names: list[str] = []
    i = 2
    while i < len(parts):
        part = parts[i]
        if part.endswith(".xml"):
            names.append(part[:-4])
            return (cfg_root, names) if names else None
        names.append(part)
        i += 1
        if i >= len(parts):
            return (cfg_root, names) if names else None
        if parts[i] == "Subsystems":
            i += 1
            continue
        # Файлы внутри каталога объекта (Ext и т.п.) — объект уже в names.
        return (cfg_root, names) if names else None
    return (cfg_root, names) if names else None


def _subsystem_xml_path(cfg_root: str, names: list[str]) -> str:
    """Путь к XML дескриптору по цепочке имён."""
    if not names:
        raise ValueError("empty subsystem chain")
    out: list[str] = [cfg_root, "Subsystems"]
    for idx, name in enumerate(names):
        if idx > 0:
            out.append("Subsystems")
        if idx == len(names) - 1:
            out.append(f"{name}.xml")
        else:
            out.append(name)
    return "/".join(out)


def _git_show_text(repo: Path, rev: str, path_posix: str) -> Optional[str]:
    safe_rev = _normalize_git_rev(rev)
    p = subprocess.run(
        _git_argv(repo, "show", f"{safe_rev}:{path_posix}"),
        capture_output=True,
    )
    if p.returncode != 0:
        return None
    return p.stdout.decode("utf-8-sig", errors="replace")


def _read_source_text(
    repo: Path, path_posix: str, *, commit: str, worktree: bool
) -> Optional[str]:
    norm = path_posix.replace("\\", "/")
    if worktree:
        fp = repo / norm
        if not fp.is_file():
            return None
        return fp.read_text(encoding="utf-8-sig")
    return _git_show_text(repo, commit, norm)


def _subsystem_base_text(repo: Path, path_posix: str, *, commit: str, worktree: bool) -> Optional[str]:
    """База для diff: HEAD (working-tree) или commit^ (commit mode)."""
    norm = path_posix.replace("\\", "/")
    if worktree:
        return _git_show_text(repo, "HEAD", norm)
    # parent commit; для корневого коммита базы нет
    parent = subprocess.run(
        _git_argv(repo, "rev-parse", f"{commit}^"),
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if parent.returncode != 0:
        return None
    return _git_show_text(repo, parent.stdout.strip(), norm)


_RX_XML_SECTION = re.compile(
    r"<(?P<tag>Content|ChildObjects)(?P<attrs>\s[^>]*)?(?:/>|>(?P<body>.*?)</(?P=tag)>)",
    re.S,
)
_RX_CONTENT_ITEM = re.compile(r"<xr:Item\b[^>]*>.*?</xr:Item>", re.S)
_RX_CHILD_SUBSYSTEM = re.compile(r"<Subsystem>.*?</Subsystem>", re.S)


def _section_inner(xml_text: str, tag: str) -> Optional[str]:
    for m in _RX_XML_SECTION.finditer(xml_text):
        if m.group("tag") == tag:
            if m.group("body") is None:
                return ""
            return m.group("body")
    return None


def _content_item_key(item_xml: str) -> str:
    m = re.search(r">\s*([^<>]+?)\s*<", item_xml)
    return (m.group(1).strip() if m else item_xml.strip())


def _child_subsystem_key(el_xml: str) -> str:
    m = re.search(r"<Subsystem>\s*([^<]+?)\s*</Subsystem>", el_xml)
    return (m.group(1).strip() if m else el_xml.strip())


def _added_content_items(old_xml: Optional[str], new_xml: str) -> list[str]:
    new_body = _section_inner(new_xml, "Content")
    if new_body is None:
        return []
    new_items = _RX_CONTENT_ITEM.findall(new_body)
    if old_xml is None:
        return new_items
    old_body = _section_inner(old_xml, "Content") or ""
    old_keys = {_content_item_key(x) for x in _RX_CONTENT_ITEM.findall(old_body)}
    return [x for x in new_items if _content_item_key(x) not in old_keys]


def _added_child_subsystems(old_xml: Optional[str], new_xml: str) -> list[str]:
    new_body = _section_inner(new_xml, "ChildObjects")
    if new_body is None:
        return []
    new_items = _RX_CHILD_SUBSYSTEM.findall(new_body)
    if old_xml is None:
        return new_items
    old_body = _section_inner(old_xml, "ChildObjects") or ""
    old_keys = {_child_subsystem_key(x) for x in _RX_CHILD_SUBSYSTEM.findall(old_body)}
    return [x for x in new_items if _child_subsystem_key(x) not in old_keys]


def _replace_xml_section(xml_text: str, tag: str, elements: list[str]) -> str:
    """Заменяет тело <tag>…</tag> списком дочерних элементов (или делает пустым)."""
    if elements:
        inner = "\n" + "\n".join(f"\t\t\t\t{el.strip()}" for el in elements) + "\n\t\t\t"
        repl = f"<{tag}>{inner}</{tag}>"
    else:
        repl = f"<{tag}/>"

    out: list[str] = []
    last = 0
    replaced = False
    for m in _RX_XML_SECTION.finditer(xml_text):
        out.append(xml_text[last : m.start()])
        if m.group("tag") == tag:
            out.append(repl)
            replaced = True
        else:
            out.append(m.group(0))
        last = m.end()
    out.append(xml_text[last:])
    if replaced:
        return "".join(out)

    close = re.search(r"</Subsystem>\s*</MetaDataObject>", xml_text)
    if close:
        insert_at = close.start()
        return xml_text[:insert_at] + f"\t\t{repl}\n\t" + xml_text[insert_at:]
    return xml_text


def _merge_child_subsystem_elements(
    from_diff: list[str], force_names: set[str]
) -> list[str]:
    keys = {_child_subsystem_key(x) for x in from_diff}
    out = list(from_diff)
    for name in sorted(force_names):
        if name not in keys:
            out.append(f"<Subsystem>{name}</Subsystem>")
            keys.add(name)
    return out


def _build_patched_subsystem_xml(
    new_xml: str,
    old_xml: Optional[str],
    *,
    force_child_names: Optional[set[str]] = None,
) -> str:
    """Properties из new; Content/ChildObjects — только добавленные (+ force children)."""
    content = _added_content_items(old_xml, new_xml)
    children = _merge_child_subsystem_elements(
        _added_child_subsystems(old_xml, new_xml),
        force_child_names or set(),
    )
    text = _replace_xml_section(new_xml, "Content", content)
    text = _replace_xml_section(text, "ChildObjects", children)
    return text


def _build_ancestor_subsystem_xml(
    source_xml: str, child_names: set[str]
) -> str:
    """Минимальный предок: Properties из источника, Content пустой, ChildObjects = child_names."""
    children = [f"<Subsystem>{n}</Subsystem>" for n in sorted(child_names)]
    text = _replace_xml_section(source_xml, "Content", [])
    text = _replace_xml_section(text, "ChildObjects", children)
    return text


class SubsystemPatchPlan:
    __slots__ = ("leaf_xml_paths", "ancestor_children", "top_bundle_keys")

    def __init__(self) -> None:
        self.leaf_xml_paths: set[str] = set()
        # ancestor xml path -> set of direct child subsystem names required by nesting
        self.ancestor_children: dict[str, set[str]] = {}
        self.top_bundle_keys: set[str] = set()

    @property
    def has_work(self) -> bool:
        return bool(self.leaf_xml_paths or self.ancestor_children)


def _plan_subsystem_patches(changed: list[str]) -> SubsystemPatchPlan:
    plan = SubsystemPatchPlan()
    for raw in changed:
        norm = raw.replace("\\", "/").strip()
        if not norm or norm.endswith("Configuration.xml") or norm.endswith("ConfigDumpInfo.xml"):
            continue
        chain = _parse_subsystem_chain(norm)
        if not chain:
            continue
        cfg_root, names = chain
        if not names:
            continue
        leaf = _subsystem_xml_path(cfg_root, names)
        plan.leaf_xml_paths.add(leaf)
        plan.top_bundle_keys.add(f"{cfg_root}/Subsystems/{names[0]}")
        for i in range(len(names) - 1):
            anc = _subsystem_xml_path(cfg_root, names[: i + 1])
            child_name = names[i + 1]
            plan.ancestor_children.setdefault(anc, set()).add(child_name)
    return plan


def _write_text_to_dest(dest: Path, rel_posix: str, text: str) -> None:
    parts = _safe_rel_parts(rel_posix, what="запись в DestRoot")
    out = dest.joinpath(*parts)
    out.parent.mkdir(parents=True, exist_ok=True)
    if not _path_is_under(dest, out):
        raise SystemExit(f"Запись вне DestRoot: {rel_posix}")
    data = text
    if data.startswith("\ufeff"):
        data = data.lstrip("\ufeff")
    out.write_text(data, encoding="utf-8")


def write_subsystem_patches(
    repo: Path,
    commit: str,
    changed: list[str],
    dest: Path,
    *,
    worktree: bool,
) -> SubsystemPatchPlan:
    """
    Собирает XML подсистем из diff (добавленные Content/ChildObjects) и минимальных предков.
    Не копирует каталоги подсистем целиком.
    """
    plan = _plan_subsystem_patches(changed)
    if not plan.has_work:
        return plan

    print(
        f"Подсистемы: patch XML={len(plan.leaf_xml_paths)}, "
        f"предков={len(plan.ancestor_children)} (без full-copy дерева):"
    )

    written: set[str] = set()
    for leaf in sorted(plan.leaf_xml_paths):
        new_xml = _read_source_text(repo, leaf, commit=commit, worktree=worktree)
        if new_xml is None:
            print(f"  ! нет источника {leaf}", file=sys.stderr)
            continue
        old_xml = _subsystem_base_text(repo, leaf, commit=commit, worktree=worktree)
        force = plan.ancestor_children.get(leaf, set())
        patched = _build_patched_subsystem_xml(
            new_xml, old_xml, force_child_names=force
        )
        n_content = len(_added_content_items(old_xml, new_xml))
        n_child = len(
            _merge_child_subsystem_elements(
                _added_child_subsystems(old_xml, new_xml), force
            )
        )
        print(f"  {leaf}  (+Content={n_content}, +ChildObjects={n_child})")
        _write_text_to_dest(dest, leaf, patched)
        written.add(leaf)

    for anc, children in sorted(plan.ancestor_children.items()):
        if anc in written:
            continue
        src_xml = _read_source_text(repo, anc, commit=commit, worktree=worktree)
        if src_xml is None:
            top_name = Path(anc).name[:-4] if anc.endswith(".xml") else Path(anc).name
            fmt = detect_dump_format_version(dest) if dest.is_dir() else DEFAULT_DUMP_FORMAT_VERSION
            src_xml = (
                '<?xml version="1.0" encoding="UTF-8"?>\n'
                '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" '
                'xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" '
                'xmlns:xs="http://www.w3.org/2001/XMLSchema" '
                'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
                f'version="{fmt}">\n'
                '\t<Subsystem uuid="00000000-0000-0000-0000-000000000000">\n'
                f"\t\t<Properties>\n\t\t\t<Name>{top_name}</Name>\n"
                "\t\t\t<Content/>\n\t\t</Properties>\n"
                "\t\t<ChildObjects/>\n"
                "\t</Subsystem>\n</MetaDataObject>\n"
            )
        patched = _build_ancestor_subsystem_xml(src_xml, children)
        print(f"  {anc}  (ancestor ChildObjects={sorted(children)})")
        _write_text_to_dest(dest, anc, patched)
        written.add(anc)

    return plan


def _expand_to_bundle_paths(
    repo: Path, rel_path: str, *, commit: str, worktree: bool
) -> list[str]:
    """rel_path — путь от корня репозитория с прямыми слешами."""
    p = rel_path.replace("\\", "/")
    parts = p.split("/")
    if not parts:
        return [rel_path]

    root = parts[0]
    if root not in CONFIG_ROOTS:
        return [rel_path]

    if len(parts) == 2 and parts[1] == "Configuration.xml":
        return []

    if len(parts) < 3:
        return [rel_path]

    type_folder = parts[1]
    if type_folder not in TYPE_FOLDERS:
        return [rel_path]

    # Subsystems: не разворачивать в полный бандл (xml+каталог). Дескрипторы — через patch;
    # прочие файлы (редко Ext) — только конкретный путь.
    if type_folder == "Subsystems":
        if _is_subsystem_descriptor_path(p):
            return []
        if _path_exists_in_source(repo, p, commit=commit, worktree=worktree):
            return [p]
        return []

    obj_part = parts[2]
    if obj_part.endswith(".xml"):
        name = obj_part[:-4]
    else:
        name = obj_part

    base = f"{root}/{type_folder}/{name}"
    candidates = [f"{base}.xml", base]
    out: list[str] = []
    for c in candidates:
        if _path_exists_in_source(repo, c, commit=commit, worktree=worktree):
            out.append(c)
    # Rename/delete: в diff есть старый путь, в дереве коммита его уже нет —
    # не отдавать в git archive (иначе exit 128 «did not match any files»).
    return out


def _collect_archive_paths(
    repo: Path, commit: str, changed: list[str], *, worktree: bool
) -> list[str]:
    seen: set[str] = set()
    ordered: list[str] = []
    for path in changed:
        if path.endswith("Configuration.xml") or path.endswith("ConfigDumpInfo.xml"):
            continue
        norm = path.replace("\\", "/")
        if not _path_under_config_roots(norm):
            continue
        for ap in _expand_to_bundle_paths(repo, norm, commit=commit, worktree=worktree):
            if ap.endswith("ConfigDumpInfo.xml") or ap.endswith("Configuration.xml"):
                continue
            if not _path_exists_in_source(repo, ap, commit=commit, worktree=worktree):
                continue
            if ap not in seen:
                seen.add(ap)
                ordered.append(ap)
    return ordered


def _bundle_key_from_path(path_posix: str) -> Optional[str]:
    """Ключ объекта: <ConfigRoot>/<TypeFolder>/<Name> без .xml."""
    p = path_posix.replace("\\", "/").strip()
    parts = p.split("/")
    if len(parts) < 3 or parts[0] not in CONFIG_ROOTS:
        return None
    if parts[1] not in TYPE_FOLDERS:
        return None
    name = parts[2]
    if name.endswith(".xml"):
        name = name[:-4]
    return f"{parts[0]}/{parts[1]}/{name}"


def _bundle_keys_from_paths(paths: list[str]) -> list[str]:
    seen: set[str] = set()
    ordered: list[str] = []
    for path in paths:
        key = _bundle_key_from_path(path)
        if key and key not in seen:
            seen.add(key)
            ordered.append(key)
    return ordered


def _manifest_file(dest: Path) -> Path:
    return dest / SYNC_MANIFEST_FILE


def _read_manifest_bundles(dest: Path) -> list[str]:
    mf = _manifest_file(dest)
    if not mf.is_file():
        return []
    try:
        data = json.loads(mf.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return []
    if not isinstance(data, dict):
        return []
    raw = data.get("bundles")
    if not isinstance(raw, list):
        return []
    out: list[str] = []
    seen: set[str] = set()
    for item in raw:
        if not isinstance(item, str):
            continue
        key = item.strip().replace("\\", "/")
        if key and key not in seen:
            seen.add(key)
            out.append(key)
    return out


def _write_manifest_bundles(dest: Path, bundles: list[str]) -> None:
    dest.mkdir(parents=True, exist_ok=True)
    payload = {
        "version": SYNC_MANIFEST_VERSION,
        "updated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "bundles": sorted(set(b.replace("\\", "/") for b in bundles if b.strip())),
    }
    _manifest_file(dest).write_text(
        json.dumps(payload, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )


def _expand_bundle_key(
    repo: Path, bundle_key: str, *, commit: str, worktree: bool
) -> list[str]:
    base = bundle_key.replace("\\", "/")
    candidates = [f"{base}.xml", base]
    out: list[str] = []
    for c in candidates:
        if _path_exists_in_source(repo, c, commit=commit, worktree=worktree):
            out.append(c)
    return out


def _remove_bundle_from_dest(dest: Path, bundle_key: str) -> None:
    raw = bundle_key.replace("\\", "/").split("/")
    if len(raw) != 3:
        return
    try:
        parts = _safe_rel_parts(bundle_key, what="manifest bundle")
    except SystemExit:
        print(f"manifest: пропуск опасного ключа: {bundle_key}", file=sys.stderr)
        return
    if len(parts) != 3:
        return
    cfg_root, type_folder, name = parts
    xml = dest / cfg_root / type_folder / f"{name}.xml"
    bundle_dir = dest / cfg_root / type_folder / name
    if xml.is_file() and _path_is_under(dest, xml):
        try:
            xml.unlink()
        except OSError:
            pass
    if bundle_dir.is_dir() and _path_is_under(dest, bundle_dir):
        shutil.rmtree(bundle_dir, ignore_errors=True)


def _bundle_config_root(bundle_key: str) -> str:
    head = bundle_key.replace("\\", "/").split("/", 1)[0]
    try:
        return _validate_path_segment(head, what="manifest root")
    except SystemExit:
        return ""


def _resolve_manifest_refresh(
    repo: Path,
    dest: Path,
    commit: str,
    *,
    worktree: bool,
) -> tuple[list[str], list[str]]:
    """
    При пустом diff: обновить объекты из manifest.
    Возвращает (archive_paths для копирования, актуальный список bundle keys).
    Ключи вне текущих CONFIG_ROOTS (корень, отключённый в этом запуске) удаляются из DestRoot и manifest.
    """
    bundles = _read_manifest_bundles(dest)
    if not bundles:
        return [], []

    archive_paths: list[str] = []
    survived: list[str] = []
    removed: list[str] = []
    dropped_roots: list[str] = []

    for key in bundles:
        root = _bundle_config_root(key)
        if root not in CONFIG_ROOTS:
            _remove_bundle_from_dest(dest, key)
            dropped_roots.append(key)
            continue
        expanded = _expand_bundle_key(repo, key, commit=commit, worktree=worktree)
        if expanded:
            archive_paths.extend(expanded)
            survived.append(key)
        else:
            _remove_bundle_from_dest(dest, key)
            removed.append(key)

    if dropped_roots:
        print(
            "manifest: объекты вне текущих корней sync удалены "
            f"(CONFIG_ROOTS={list(CONFIG_ROOTS)}):",
            file=sys.stderr,
        )
        for key in dropped_roots:
            print(f"  {key}", file=sys.stderr)

    if removed:
        print(
            "manifest: объекты удалены из выгрузки (отсутствуют в репозитории):",
            file=sys.stderr,
        )
        for key in removed:
            print(f"  {key}", file=sys.stderr)

    _write_manifest_bundles(dest, survived)
    return archive_paths, survived


def _clear_one_dump_root(dest: Path, name: str) -> None:
    """Очищает содержимое одного корня выгрузки; сам каталог оставляет."""
    try:
        safe = _validate_dump_root_name(name, what="очистка корня DestRoot")
    except SystemExit:
        print(f"очистка: пропуск опасного имени корня: {name!r}", file=sys.stderr)
        return
    p = dest / safe
    if not p.is_dir() or not _path_is_under(dest, p):
        return
    for child in list(p.iterdir()):
        if not _path_is_under(dest, child):
            continue
        try:
            if child.is_dir():
                # Не через cmd rd: имена с &/| дают injection при list2cmdline.
                shutil.rmtree(child, ignore_errors=True)
            else:
                child.unlink()
        except OSError:
            pass


def _clear_stale_extension_roots(dest: Path) -> None:
    """
    Очищает в DestRoot каталоги расширения, не входящие в текущие CONFIG_ROOTS:
    дефолтное имя Расширение и корни, ещё числящиеся в sync-manifest.
    Не трогает произвольные папки с Configuration.xml (бэкапы и т.п.).
    """
    if not dest.is_dir():
        return
    keep = {MAIN_CONFIG_ROOT}
    if EXTENSION_ROOT:
        keep.add(EXTENSION_ROOT)
    candidates: set[str] = set()
    if DEFAULT_EXTENSION_ROOT and DEFAULT_EXTENSION_ROOT not in keep:
        candidates.add(DEFAULT_EXTENSION_ROOT)
    for key in _read_manifest_bundles(dest):
        root = _bundle_config_root(key)
        if root and root not in keep:
            candidates.add(root)
    for name in sorted(candidates):
        if not (dest / name).is_dir():
            continue
        print(
            f"Sync: очистка устаревшего каталога «{name}» в DestRoot "
            f"(не входит в текущие корни sync).",
            file=sys.stderr,
        )
        _clear_one_dump_root(dest, name)


def _clear_dump_root_contents(dest: Path) -> None:
    """Удаляет всё внутри CONFIG_ROOTS и устаревших каталогов расширения."""
    if not dest.is_dir():
        return
    for name in CONFIG_ROOTS:
        _clear_one_dump_root(dest, name)
    _clear_stale_extension_roots(dest)


def _extract_archive(repo: Path, commit: str, paths: list[str], dest: Path) -> None:
    if not paths:
        return
    rev = _normalize_git_rev(commit)
    # Явный --format до tree-ish; rev уже без ведущего «-».
    cmd = _git_argv(repo, "archive", "--format=tar", rev, "--", *paths)
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if p.returncode != 0:
        raise subprocess.CalledProcessError(
            p.returncode, cmd, output=p.stdout, stderr=p.stderr
        )
    blob = p.stdout
    bio = io.BytesIO(blob)
    with tarfile.open(fileobj=bio, mode="r:*") as tar:
        try:
            tar.extractall(dest, filter="data")
        except TypeError:
            tar.extractall(dest)


def _copy_paths_from_worktree(repo: Path, paths: list[str], dest: Path) -> None:
    """Копирует префиксы (файл или каталог) из рабочей копии в dest с той же относительной иерархией."""
    for path_posix in paths:
        if path_posix.endswith("ConfigDumpInfo.xml") or path_posix.endswith("Configuration.xml"):
            continue
        try:
            parts = _safe_rel_parts(path_posix, what="копирование в DestRoot")
        except SystemExit:
            print(f"копирование: пропуск опасного пути: {path_posix}", file=sys.stderr)
            continue
        src = repo.joinpath(*parts)
        if not src.exists():
            continue
        dst = dest.joinpath(*parts)
        if not _path_is_under(dest, dst) and not _path_is_under(dest, dst.parent):
            print(f"копирование: путь вне DestRoot: {path_posix}", file=sys.stderr)
            continue
        if src.is_file():
            if src.name in ("ConfigDumpInfo.xml", "Configuration.xml"):
                continue
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)
        elif src.is_dir():
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copytree(src, dst, dirs_exist_ok=True, ignore=shutil.ignore_patterns("ConfigDumpInfo.xml", "Configuration.xml"))


def _archive_in_batches(
    repo: Path,
    commit: str,
    paths: list[str],
    dest: Path,
    batch_size: int,
    *,
    worktree: bool = False,
) -> None:
    for i in range(0, len(paths), batch_size):
        chunk = paths[i : i + batch_size]
        if worktree:
            _copy_paths_from_worktree(repo, chunk, dest)
        else:
            _extract_archive(repo, commit, chunk, dest)


def _full_tree_copy_from_worktree(
    repo: Path, dest: Path, roots: list[str] | None = None
) -> None:
    selected = list(roots) if roots is not None else list(CONFIG_ROOTS)
    for root in selected:
        src = repo / root
        if not src.is_dir():
            raise SystemExit(
                f"В рабочей копии нет каталога {root!r} под {repo}"
            )
        dst = dest / root
        dst.mkdir(parents=True, exist_ok=True)
        # FullTree: Configuration.xml из рабочей копии сохраняем (иначе Normalize
        # создаст новый uuid/Name). ConfigDumpInfo.xml по-прежнему не копируем.
        shutil.copytree(
            src,
            dst,
            dirs_exist_ok=True,
            ignore=shutil.ignore_patterns("ConfigDumpInfo.xml"),
        )


def _form_bundle_prefix(repo_rel_posix: str) -> Optional[str]:
    """
    Префикс «пакета формы» для сравнения с git diff: ...
    /CommonForms/Имя или .../Documents/Имя/Forms/ИмяФормы.
    """
    parts = repo_rel_posix.replace("\\", "/").split("/")
    if len(parts) < 3:
        return None
    if "Forms" in parts:
        i = parts.index("Forms")
        if i + 1 < len(parts):
            return "/".join(parts[: i + 2])
        return None
    if len(parts) >= 2 and parts[-2] == "Ext":
        return "/".join(parts[:-2])
    return None


def strip_unchanged_form_commands(dest: Path, changed_paths: list[str]) -> int:
    """
    В формах, не затронутых коммитом (ни Form.xml, ни каталог формы), удаляет узлы <Command>...</Command>.
    Снижает ошибки загрузки из-за StandardCommand.OpenByValue к объектам вне фрагмента.
    """
    changed = {p.replace("\\", "/").strip() for p in changed_paths if p.strip()}
    removed = 0
    for cfg_root in CONFIG_ROOTS:
        cfg = dest / cfg_root
        if not cfg.is_dir():
            continue
        for form_xml in cfg.rglob("Form.xml"):
            if form_xml.parent.name != "Ext":
                continue
            try:
                rel = form_xml.resolve().relative_to((dest / cfg_root).resolve())
            except ValueError:
                continue
            rel_posix = f"{cfg_root}/{rel.as_posix().replace(chr(92), '/')}"
            bundle = _form_bundle_prefix(rel_posix)
            if not bundle:
                continue
            touched = any(c == rel_posix or c.startswith(bundle + "/") for c in changed)
            if touched:
                continue
            text = form_xml.read_text(encoding="utf-8")
            new_text = text
            # Панель навигации: <Item><Command>…StandardCommand.OpenByValue…</Command>…</Item>
            new_text, n_nav = re.subn(
                r"\s*<Item>\s*<Command>\s*[\s\S]*?StandardCommand\.OpenByValue[\s\S]*?</Command>[\s\S]*?</Item>\s*",
                "\n",
                new_text,
            )
            # Кнопки и пр.: однострочный <Command>текст</Command> без вложенных тегов
            new_text, n_cmd = re.subn(
                r"[ \t]*<Command>\s*[^<]*</Command>[ \t]*\r?\n?",
                "",
                new_text,
            )
            n = n_nav + n_cmd
            if n and new_text != text:
                form_xml.write_text(new_text, encoding="utf-8")
            removed += n
    return removed


def _append_synthetic_git_fallback_log(
    dest: Path,
    *,
    repo: Path,
    commit: str,
    round_idx: int,
    cfg_root: str,
    md_tag: str,
    obj_name: str,
    git_paths_added: list[str],
) -> None:
    """
    Фиксирует аварийный добор из git для объекта заглушиваемого типа — для последующей доработки
    Expand-MetadataReferencesInText / metadata_checks / Get-SyntheticMetadataBodyXml.
    """
    log_path = dest / PULL_DEPS_GIT_FALLBACK_LOG
    ts = datetime.now(timezone.utc).isoformat(timespec="seconds")
    paths_part = ";".join(git_paths_added) if git_paths_added else "(none)"
    line = (
        f"{ts}\tGIT_FALLBACK_SYNTHETIC\t"
        f"round={round_idx}\tcommit={commit}\t"
        f"repo={repo.resolve()}\t"
        f"cfg_root={cfg_root}\tmd_tag={md_tag}\tobj_name={obj_name}\t"
        f"git_paths={paths_part}\t"
        f"todo=add_stub_or_align_dependency_scan\n"
    )
    log_path.parent.mkdir(parents=True, exist_ok=True)
    if not log_path.is_file() or log_path.stat().st_size == 0:
        header = (
            "# Аварийный добор (--deps-git-fallback): объект типа со штатной заглушкой всё ещё «висячий» "
            "после DependencyStubsOnly.\n"
            "# Действие: проверить синхронизацию правил metadata_checks и Expand-MetadataReferencesInText; "
            "при необходимости расширить Get-SyntheticMetadataBodyXml.\n"
            "# Формат: UTC_ISO\\tGIT_FALLBACK_SYNTHETIC\\tполя через \\t…\n"
        )
        line = header + line
    with open(log_path, "a", encoding="utf-8") as f:
        f.write(line)


def _ensure_configuration_xml(dump: Path) -> None:
    """Создаёт Configuration.xml по файлам выгрузки, если его ещё нет (без заглушек)."""
    if (dump / "Configuration.xml").is_file():
        return
    ps1 = _SCRIPTS_DIR / "Normalize-ConfigurationDump.ps1"
    if not ps1.is_file():
        raise FileNotFoundError(f"Не найден {ps1}")
    cmd = [
        "powershell.exe",
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        str(ps1),
        "-DumpRoot",
        str(dump.resolve()),
        "-MainConfigRootName",
        MAIN_CONFIG_ROOT,
        "-ExtensionRootName",
        EXTENSION_ROOT,
    ]
    # Кастомный --extension-root: leaf ≠ дефолт «Расширение» — явно режим расширения.
    if EXTENSION_ROOT and dump.name == EXTENSION_ROOT:
        cmd.append("-AsConfigurationExtension")
    env = os.environ.copy()
    # Не подмешивать user.settings.json во вложенный Normalize из sync.
    env["CONFIGDUMP_NO_USER_SETTINGS"] = "1"
    subprocess.run(cmd, check=True, env=env)


def _rebuild_configuration_child_objects(dump: Path) -> int:
    """Пересобирает ChildObjects в Configuration.xml строго по файлам на диске.

    Полный Configuration.xml источника объявляет все объекты конфигурации (тысячи).
    Фрагмент содержит только изменённые объекты и заглушки. Если оставить полный
    ChildObjects, конфигуратор при /LoadConfigFromFiles требует файл для каждого
    объявленного объекта («Файл объекта не существует»), а сборщик заглушек
    синтезирует тысячи неполных объектов, на которых Load падает
    («Неизвестный объект метаданных - InformationRegister.X.Dimension.Y»).

    Возвращает число изменённых строк ChildObjects.
    """
    import sys

    from .metadata_checks import rebuild_configuration_child_objects

    changes = rebuild_configuration_child_objects(dump)
    if changes:
        print(
            f"Configuration.xml ({dump.name}): ChildObjects пересобран по файлам на диске, "
            f"изменено строк: {len(changes)}"
        )
        for row in changes[:20]:
            print(" ", row)
        if len(changes) > 20:
            print(f"  … ещё {len(changes) - 20}")
    return len(changes)


def _pull_dynamic_list_main_tables_from_git(
    repo: Path,
    commit: str,
    dest: Path,
    batch_size: int,
    *,
    worktree: bool = False,
    sync_archive_paths: list[str] | None = None,
) -> int:
    """Добор урезанных .xml MainTable для DynamicList из эталона репозитория (до заглушек)."""
    import sys

    from .metadata_checks import (
        collect_dynamic_list_main_table_pairs,
        pairs_from_archive_paths,
        pull_dynamic_list_main_table_bundles,
    )

    total = 0
    src = "рабочая копия" if worktree else "эталон репозитория"
    for cfg_root in CONFIG_ROOTS:
        dump = dest / cfg_root
        ref = repo / cfg_root
        if not dump.is_dir() or not ref.is_dir():
            continue
        if not collect_dynamic_list_main_table_pairs(dump):
            continue
        skip_pairs: set[tuple[str, str]] | None = None
        if sync_archive_paths:
            skip_pairs = pairs_from_archive_paths(
                sync_archive_paths, config_root=cfg_root
            )
        main_ref = None
        main_dump = None
        if EXTENSION_ROOT and cfg_root == EXTENSION_ROOT:
            cand_ref = repo / MAIN_CONFIG_ROOT
            cand_dump = dest / MAIN_CONFIG_ROOT
            if cand_ref.is_dir():
                main_ref = cand_ref
            if cand_dump.is_dir():
                main_dump = cand_dump
        pulled = pull_dynamic_list_main_table_bundles(
            dump,
            ref,
            overwrite=True,
            skip_minimize_pairs=skip_pairs,
            main_reference_root=main_ref,
            main_dump_root=main_dump,
        )
        if not pulled:
            continue
        print(
            f"pull-deps: DynamicList MainTable ({src}): {len(pulled)} объектов ({cfg_root})",
            file=sys.stderr,
        )
        for p in pulled:
            print(f"  {cfg_root}/{p.replace(chr(92), '/')}", file=sys.stderr)
        total += len(pulled)
    return total


def _run_dependency_stubs_only(
    dump: Path,
    reference_root: Path | None = None,
    *,
    main_configuration_root: Path | None = None,
) -> None:
    """Тот же алгоритм, что -EnsureDependencyStubs, без переноса и без перезаписи Configuration.xml."""
    ps1 = _SCRIPTS_DIR / "Normalize-ConfigurationDump.ps1"
    if not ps1.is_file():
        raise FileNotFoundError(f"Не найден {ps1}")
    cmd = [
        "powershell.exe",
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        str(ps1),
        "-DumpRoot",
        str(dump.resolve()),
        "-DependencyStubsOnly",
        "-MainConfigRootName",
        MAIN_CONFIG_ROOT,
        "-ExtensionRootName",
        EXTENSION_ROOT,
    ]
    if EXTENSION_ROOT and dump.name == EXTENSION_ROOT:
        cmd.append("-AsConfigurationExtension")
    if reference_root is not None and reference_root.is_dir():
        cmd.extend(
            [
                "-ReferenceConfigurationRoot",
                str(reference_root.resolve()),
            ]
        )
    if main_configuration_root is not None and main_configuration_root.is_dir():
        cmd.extend(
            [
                "-MainConfigurationReferenceRoot",
                str(main_configuration_root.resolve()),
            ]
        )
    env = os.environ.copy()
    env["CONFIGDUMP_NO_USER_SETTINGS"] = "1"
    subprocess.run(cmd, check=True, env=env)


def _pull_dependency_round(
    repo: Path,
    commit: str,
    dest: Path,
    *,
    git_fallback_for_synthetic: bool = True,
    round_idx: int = 1,
    worktree: bool = False,
) -> list[str]:
    """
    Пути в git для объектов, которые нельзя закрыть заглушкой, либо (опционально) fallback,
    если после заглушки объект всё ещё отсутствует.
    """
    import sys

    from .metadata_checks import get_child_keys, missing_metadata_pairs

    seen: set[str] = set()
    ordered: list[str] = []

    def add_bundle(cfg_root: str, folder: str, name: str) -> list[str]:
        added: list[str] = []
        base = f"{cfg_root}/{folder}/{name}"
        if _path_exists_in_source(repo, f"{base}.xml", commit=commit, worktree=worktree):
            p = f"{base}.xml"
            if p not in seen:
                seen.add(p)
                ordered.append(p)
                added.append(p)
        if _path_exists_in_source(repo, base, commit=commit, worktree=worktree):
            if base not in seen:
                seen.add(base)
                ordered.append(base)
                added.append(base)
        return added

    for cfg_root in CONFIG_ROOTS:
        dump = dest / cfg_root
        if not dump.is_dir():
            continue
        if not (dump / "Configuration.xml").is_file():
            continue
        if not get_child_keys(dump):
            print(
                f"pull-deps: пропуск {cfg_root}: в Configuration.xml нет объектов (ChildObjects) — "
                "сначала Normalize-ConfigurationDump.ps1 или полная выгрузка.",
                file=sys.stderr,
            )
            continue
        merge_main = None
        if EXTENSION_ROOT and cfg_root == EXTENSION_ROOT:
            cand_main = dest / MAIN_CONFIG_ROOT
            if cand_main.is_dir():
                merge_main = cand_main
        for tag, name in missing_metadata_pairs(dump, merge_child_keys_from=merge_main):
            folder = MD_TAG_TO_FOLDER.get(tag)
            if not folder:
                continue
            if (dump / folder / f"{name}.xml").is_file():
                continue
            prefer_stub = _md_tag_prefers_synthetic(tag)
            if prefer_stub:
                if not git_fallback_for_synthetic:
                    continue
                print(
                    f"pull-deps: резервное копирование для типа с заглушкой (объект всё ещё не в выгрузке): {tag}.{name}",
                    file=sys.stderr,
                )
                git_added = add_bundle(cfg_root, folder, name)
                _append_synthetic_git_fallback_log(
                    dest,
                    repo=repo,
                    commit=commit if not worktree else "working-tree",
                    round_idx=round_idx,
                    cfg_root=cfg_root,
                    md_tag=tag,
                    obj_name=name,
                    git_paths_added=git_added,
                )
            else:
                print(
                    f"pull-deps: тип без алгоритма заглушки — копирование из репозитория: {tag}.{name}",
                    file=sys.stderr,
                )
                add_bundle(cfg_root, folder, name)
    return ordered


def pull_metadata_dependencies(
    repo: Path,
    commit: str,
    dest: Path,
    batch_size: int,
    max_rounds: int = 12,
    *,
    git_fallback_for_synthetic: bool = False,
    worktree: bool = False,
    sync_archive_paths: list[str] | None = None,
) -> None:
    """
    После инкрементного копирования:
      1) pull-dynamic-list MainTable (без минимизации объектов из sync_archive_paths и полных bundle);
      2) Normalize-ConfigurationDump.ps1 -DependencyStubsOnly;
      3) из git — типы без алгоритма заглушки (UNSTUBBABLE_MD_TAGS и пр.).
    ChildObjects корня пересобирается по файлам на диске; Properties и uuid Configuration.xml не трогаются.
    """
    import sys

    _pull_dynamic_list_main_tables_from_git(
        repo,
        commit,
        dest,
        batch_size,
        worktree=worktree,
        sync_archive_paths=sync_archive_paths,
    )

    for cfg_root in CONFIG_ROOTS:
        dump = dest / cfg_root
        if not dump.is_dir():
            continue
        _ensure_configuration_xml(dump)
        # Ключевой шаг: ChildObjects корня — только по реально собранным файлам
        # (изменённые объекты). Иначе заглушки добираются по полному списку
        # Configuration.xml источника и фрагмент раздувается до всей конфигурации.
        _rebuild_configuration_child_objects(dump)

    for cfg_root in CONFIG_ROOTS:
        dump = dest / cfg_root
        if not dump.is_dir():
            continue
        from .metadata_checks import get_child_keys

        main_for_ext: Path | None = None
        if EXTENSION_ROOT and cfg_root == EXTENSION_ROOT:
            cand_main = dest / MAIN_CONFIG_ROOT
            if cand_main.is_dir():
                main_for_ext = cand_main
        print(f"pull-deps: синтетические заглушки (-DependencyStubsOnly) для {cfg_root}…")
        try:
            ref_for_tabs = repo / cfg_root
            _run_dependency_stubs_only(
                dump,
                reference_root=ref_for_tabs if ref_for_tabs.is_dir() else None,
                main_configuration_root=main_for_ext,
            )
        except subprocess.CalledProcessError as e:
            print(f"pull-deps: ошибка PowerShell при создании заглушек: {e}", file=sys.stderr)
            raise
        # Заглушки добавлены — вернуть их в ChildObjects корня (только реальные файлы).
        _rebuild_configuration_child_objects(dump)

    for r in range(max_rounds):
        paths = _pull_dependency_round(
            repo,
            commit,
            dest,
            git_fallback_for_synthetic=git_fallback_for_synthetic,
            round_idx=r + 1,
            worktree=worktree,
        )
        if not paths:
            if r == 0:
                print("pull-deps: из репозитория добирать нечего (после заглушек).")
            break
        src = "рабочая копия" if worktree else "репозитория (снимок в архиве)"
        print(f"pull-deps: раунд {r + 1}, источник {src}: {len(paths)} путей")
        for p in paths:
            print(" ", p)
        _archive_in_batches(
            repo, commit, paths, dest, batch_size, worktree=worktree
        )
        for cfg_root in CONFIG_ROOTS:
            dump = dest / cfg_root
            if dump.is_dir():
                _rebuild_configuration_child_objects(dump)


def _full_tree_roots(repo: Path, commit: str) -> list[str]:
    """Корни для FullTree: обязателен MAIN_CONFIG_ROOT; EXTENSION_ROOT — только если есть в снимке."""
    rev = _normalize_git_rev(commit)
    raw = subprocess.check_output(
        _git_argv(repo, "ls-tree", "-d", "--name-only", rev),
        text=True,
        encoding="utf-8",
        stderr=subprocess.DEVNULL,
    )
    present = {ln.strip() for ln in raw.splitlines() if ln.strip()}
    if MAIN_CONFIG_ROOT not in present:
        raise SystemExit(
            f"В {commit} нет каталога основной выгрузки «{MAIN_CONFIG_ROOT}». "
            f"Корневые каталоги: {sorted(present)!r}"
        )
    selected = [MAIN_CONFIG_ROOT]
    if EXTENSION_ROOT:
        if EXTENSION_ROOT in present:
            selected.append(EXTENSION_ROOT)
        else:
            print(
                f"FullTree: каталог расширения «{EXTENSION_ROOT}» отсутствует в {commit} — пропуск.",
                file=sys.stderr,
            )
    return selected


def _full_tree_roots_worktree(repo: Path) -> list[str]:
    """Корни FullTree из рабочей копии: обязателен MAIN_CONFIG_ROOT."""
    if not (repo / MAIN_CONFIG_ROOT).is_dir():
        raise SystemExit(
            f"В рабочей копии нет каталога основной выгрузки «{MAIN_CONFIG_ROOT}»."
        )
    selected = [MAIN_CONFIG_ROOT]
    if EXTENSION_ROOT:
        if (repo / EXTENSION_ROOT).is_dir():
            selected.append(EXTENSION_ROOT)
        else:
            print(
                f"FullTree: каталог расширения «{EXTENSION_ROOT}» отсутствует в рабочей копии — пропуск.",
                file=sys.stderr,
            )
    return selected


def main(argv: list[str] | None = None) -> int:
    if sys.platform == "win32":
        try:
            if hasattr(sys.stdout, "reconfigure"):
                sys.stdout.reconfigure(encoding="utf-8", errors="replace")
            if hasattr(sys.stderr, "reconfigure"):
                sys.stderr.reconfigure(encoding="utf-8", errors="replace")
        except OSError:
            pass

    ap = argparse.ArgumentParser(
        description="Копирование выгрузки 1С в каталог назначения (объекты целиком или полные деревья)."
    )
    ap.add_argument(
        "--mode",
        choices=("incremental", "full_tree"),
        default="incremental",
        help="инкрементный — по списку изменений, целые объекты; полное_дерево — полная замена корней "
        "(основная КФ обязательна; расширение — если есть в источнике; значения: incremental, full_tree)",
    )
    ap.add_argument(
        "--repo",
        type=Path,
        default=None,
        help="Корень git-репозитория с выгрузкой. Если не задан — только когда toolkit лежит внутри такого репо "
        "(есть .git и каталог --main-root).",
    )
    ap.add_argument(
        "--dest",
        type=Path,
        required=True,
        help="Каталог назначения (внутри — каталоги --main-root и --extension-root)",
    )
    ap.add_argument(
        "--main-root",
        default=DEFAULT_MAIN_CONFIG_ROOT,
        help=f"Имя каталога основной выгрузки (по умолчанию {DEFAULT_MAIN_CONFIG_ROOT})",
    )
    ap.add_argument(
        "--extension-root",
        default=DEFAULT_EXTENSION_ROOT,
        help=f"Имя каталога расширения (по умолчанию {DEFAULT_EXTENSION_ROOT}). Пустая строка — только основная КФ.",
    )
    ap.add_argument(
        "--commit",
        default="HEAD",
        help="Указатель коммита снимка (при --source commit: инкрементно — изменения в этом коммите; "
        "полное_дерево — основная КФ и расширение, если оно есть в снимке). "
        "При --source working-tree для копирования не используется.",
    )
    ap.add_argument(
        "--source",
        choices=("commit", "working-tree"),
        default="commit",
        help="commit — из снимка git; working-tree — незафиксированные изменения относительно HEAD "
        "(отслеживаемые и untracked под корнями выгрузки), с диска.",
    )
    ap.add_argument(
        "--batch-size",
        type=int,
        default=40,
        help="Сколько путей за один вызов архива/копирования (ограничение длины командной строки в Windows)",
    )
    ap.add_argument(
        "--no-pull-deps",
        action="store_true",
        help="После инкрементного режима не выполнять заглушки и добор зависимостей из репозитория.",
    )
    ap.add_argument(
        "--deps-git-fallback",
        action="store_true",
        help="После заглушек копировать из репозитория также объекты типов с заглушкой, если ссылка всё ещё не закрыта; "
        f"события пишутся в <dest>/{PULL_DEPS_GIT_FALLBACK_LOG}.",
    )
    ap.add_argument(
        "--pull-deps-max-rounds",
        type=int,
        default=12,
        help="Максимум раундов добора в pull-deps (после каждого раунда пересчёт отсутствующих ссылок).",
    )
    ap.add_argument(
        "--no-strip-form-commands",
        action="store_true",
        help="Не удалять <Command> в формах, не входивших в diff коммита (по умолчанию удаляются).",
    )
    ap.add_argument(
        "--no-sync-manifest",
        action="store_true",
        help="Не вести sync-manifest.json и не обновлять объекты manifest при пустом diff.",
    )
    ap.add_argument(
        "--no-clear",
        action="store_true",
        help=(
            "Не очищать корни выгрузки перед сборкой фрагмента (по умолчанию очищаются: "
            "иначе остаются заглушки и объекты прошлых прогонов, и Normalize в Load "
            "раздувает ChildObjects по ним)."
        ),
    )
    args = ap.parse_args(argv)

    configure_roots(args.main_root, args.extension_root)

    if args.repo is not None:
        repo = args.repo
    else:
        candidate = _SCRIPTS_DIR.parent
        if (candidate / ".git").exists() and (candidate / MAIN_CONFIG_ROOT).is_dir():
            repo = candidate
        else:
            print(
                "Укажите --repo: корень git-репозитория с выгрузкой "
                f"(нужны .git и каталог «{MAIN_CONFIG_ROOT}»).",
                file=sys.stderr,
            )
            return 1
    if not (repo / ".git").exists():
        print(f"Не найден каталог .git в {repo}", file=sys.stderr)
        return 1

    dest: Path = args.dest
    dest.mkdir(parents=True, exist_ok=True)
    worktree = args.source == "working-tree"
    commit = "HEAD" if worktree else _normalize_git_rev(args.commit)

    if worktree:
        subprocess.run(
            _git_argv(repo, "rev-parse", "--verify", "HEAD"),
            check=True,
            capture_output=True,
        )
    else:
        subprocess.run(
            _git_argv(repo, "rev-parse", "--verify", commit),
            check=True,
            capture_output=True,
        )

    if args.mode == "full_tree":
        _clear_dump_root_contents(dest)
        if worktree:
            roots = _full_tree_roots_worktree(repo)
            print("Очистка содержимого и полная замена корней (рабочая копия):", ", ".join(roots))
            _full_tree_copy_from_worktree(repo, dest, roots=roots)
        else:
            roots = _full_tree_roots(repo, commit)
            print("Очистка содержимого и полная замена корней:", ", ".join(roots))
            _extract_archive(repo, commit, roots, dest)
        # Configuration.xml могло отсутствовать в источнике — досоздать через Normalize.
        for cfg_root in roots:
            dump = dest / cfg_root
            if dump.is_dir():
                _ensure_configuration_xml(dump)
        print("Готово:", dest)
        return 0

    if worktree:
        changed = _changed_paths_worktree(repo)
    else:
        changed = _changed_paths(repo, commit)
    archive_paths = _collect_archive_paths(repo, commit, changed, worktree=worktree)
    subsystem_plan = _plan_subsystem_patches(changed)

    manifest_enabled = (
        not args.no_sync_manifest and args.mode == "incremental"
    )
    manifest_only = False
    from_diff = bool(archive_paths) or subsystem_plan.has_work

    if not from_diff and manifest_enabled:
        archive_paths, manifest_bundles = _resolve_manifest_refresh(
            repo, dest, commit, worktree=worktree
        )
        # После фильтрации manifest — убрать пустые/устаревшие каталоги расширения.
        _clear_stale_extension_roots(dest)
        if archive_paths:
            manifest_only = True
            src = "рабочая копия" if worktree else f"коммит {commit}"
            print(
                f"manifest refresh: diff пуст — обновление {len(manifest_bundles)} объектов "
                f"из {SYNC_MANIFEST_FILE} ({src}):"
            )
            for key in manifest_bundles:
                print(" ", key)

    if not archive_paths and not subsystem_plan.has_work and not manifest_only:
        # Даже без копирования убрать устаревшее расширение в DestRoot
        # (иначе Load может автоподхватить соседнюю непустую папку).
        _clear_stale_extension_roots(dest)
        if worktree:
            hint = (
                "Нет путей для копирования (нет изменений относительно HEAD, новых untracked-файлов "
                f"и записей в {SYNC_MANIFEST_FILE})."
            )
        else:
            hint = (
                f"Нет путей для копирования (в коммите нет изменений под корнями выгрузки "
                f"и {SYNC_MANIFEST_FILE} пуст или отключён)."
            )
        print(hint)
        return 0

    # Очистка корней выгрузки перед сборкой фрагмента — ВСЕГДА (если не --no-clear).
    # Заглушки и объекты прошлых прогонов иначе остаются на диске: Normalize в Load
    # собирает ChildObjects по всем файлам, включая их, и фрагмент раздувается до
    # полной конфигурации (тысячи неполных заглушек → ошибки /LoadConfigFromFiles).
    if not getattr(args, "no_clear", False):
        if manifest_only:
            print(
                "manifest refresh: корни выгрузки очищаются перед сборкой "
                "(объекты manifest будут скопированы заново)."
            )
        _clear_dump_root_contents(dest)
    else:
        print(
            "Очистка корней выгрузки пропущена (--no-clear): старые заглушки и объекты "
            "прошлых прогонов остаются в DestRoot."
        )
    if archive_paths:
        if worktree:
            print(
                f"Копирование {len(archive_paths)} префиксов (объекты целиком), источник: рабочая копия "
                "(изменения относительно HEAD, включая новые untracked-файлы):"
            )
        else:
            print(
                f"Копирование {len(archive_paths)} префиксов (объекты целиком), коммит {commit}:"
            )
        for p in archive_paths:
            print(" ", p)

    if archive_paths:
        _archive_in_batches(
            repo, commit, archive_paths, dest, args.batch_size, worktree=worktree
        )
    if subsystem_plan.has_work:
        write_subsystem_patches(
            repo, commit, changed, dest, worktree=worktree
        )
    if not args.no_strip_form_commands and from_diff:
        n_stripped = strip_unchanged_form_commands(dest, changed)
        if n_stripped:
            print(
                f"Формы вне списка изменений: удалено узлов <Command>: {n_stripped} "
                "(отключить: --no-strip-form-commands)."
            )
    pull_deps = not args.no_pull_deps
    if pull_deps:
        pull_metadata_dependencies(
            repo,
            commit,
            dest,
            args.batch_size,
            max_rounds=max(1, args.pull_deps_max_rounds),
            git_fallback_for_synthetic=args.deps_git_fallback,
            worktree=worktree,
            sync_archive_paths=archive_paths,
        )
    if manifest_enabled and from_diff:
        merged = sorted(
            k
            for k in (
                set(_read_manifest_bundles(dest))
                | set(_bundle_keys_from_paths(archive_paths))
                | set(subsystem_plan.top_bundle_keys)
            )
            if _bundle_config_root(k) in CONFIG_ROOTS
        )
        _write_manifest_bundles(dest, merged)
        print(
            f"manifest: записано объектов: {len(merged)} ({SYNC_MANIFEST_FILE})."
        )
    print("Готово:", dest)
    if pull_deps:
        print(
            "Подсказка: при необходимости выполните Normalize-ConfigurationDump.ps1 для пересборки "
            "Configuration.xml по всем файлам в каталоге выгрузки."
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
