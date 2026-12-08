# ConfigDump — перенос выгрузки 1С:Предприятие из git в информационную базу

Краткая шпаргалка: [QUICKSTART.md](QUICKSTART.md).

Набор PowerShell/Python-скриптов для работы с **иерархической выгрузкой конфигурации 1С** (`/DumpConfigToFiles`) в git:

- **синхронизация** выгрузки из коммита или рабочей копии в отдельный рабочий каталог;
- **подготовка фрагмента** к загрузке (нормализация, проверки зависимостей, минимальные заглушки);
- **загрузка** фрагмента в конфигуратор (`/LoadConfigFromFiles`) и выгрузка `.cf` / `.cfe`;
- **окно WPF** для тех же операций без командной строки.

Скрипты рассчитаны на сценарий «в git лежит выгрузка конфигурации, а в базе надо получить её рабочую версию» — в том числе **частичную** загрузку (только изменённые объекты), без полной замены конфигурации.

> English summary: PowerShell/Python toolkit that syncs a 1C:Enterprise configuration XML dump from git into a working folder, normalizes the fragment, validates metadata references, generates minimal stubs, and loads it into an infobase via the 1C Designer batch mode (`/LoadConfigFromFiles`). Includes a WPF UI. Windows + Windows PowerShell 5.1 + Python 3 + 1C platform.

---

## Содержание

- [Требования](#требования)
- [Как устроены каталоги](#как-устроены-каталоги)
- [Состав пакета](#состав-пакета)
- [Установка](#установка)
- [Быстрый старт](#быстрый-старт)
- [Скрипты и их параметры](#скрипты-и-их-параметры)
  - [Sync-ConfigDump.ps1](#sync-configdumpeps1)
  - [Load-ConfigurationFromFiles.ps1](#load-configurationfromfilesps1)
  - [Normalize-ConfigurationDump.ps1](#normalize-configurationdumpps1)
  - [Служебные скрипты](#служебные-скрипты)
- [Окно (UI)](#окно-ui)
- [Как это работает](#как-это-работает)
- [Типовые сценарии](#типовые-сценарии)
- [Устранение неполадок](#устранение-неполадок)
- [Структура DestRoot после sync](#структура-destroot-после-sync)
- [Лицензия](#лицензия)

---

## Требования

| Что | Версия / примечание |
|---|---|
| ОС | Windows (пути, `1cv8.exe`, WPF-окно) |
| Windows PowerShell | **5.1** (Desktop). Скрипты — UTF-8 с BOM; кириллица в путях поддерживается. PowerShell 7 не обязателен и не тестировался как основной |
| Python | **3.9+** в `PATH` или полный путь к `python.exe`. Сторонние пакеты **не нужны** |
| Платформа 1С | 8.3.x, установленный `1cv8.exe` (режим Конфигуратор / DESIGNER) |
| git | Нужен для `Sync-ConfigDump` (коммит / рабочая копия) |

Проверить окружение:

```powershell
$PSVersionTable.PSVersion      # ожидается Major = 5
python --version               # 3.9+
git --version
Get-ChildItem 'C:\Program Files\1cv8' -Recurse -Filter 1cv8.exe -ErrorAction SilentlyContinue |
    Select-Object -First 1 -ExpandProperty FullName
```

Если политика выполнения блокирует скрипты:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

Либо запускайте с `-ExecutionPolicy Bypass` (так делает UI / `.cmd`).

---

## Как устроены каталоги

Важно различать **три** места:

| Понятие | Что это | Пример |
|---|---|---|
| **Toolkit** | Этот репозиторий ConfigDump (`scripts\…`) | `C:\tools\ConfigDump` |
| **RepoRoot** | Git-репозиторий с **иерархической выгрузкой** 1С (там `.git` и папки метаданных) | `C:\repos\MyConfigDump` |
| **DestRoot** | Рабочий каталог фрагмента (сюда sync копирует объекты; отсюда load читает XML) | `D:\Work\ConfigDumpOut` |

Типичная раскладка **репозитория выгрузки** (`RepoRoot`):

```
C:\repos\MyConfigDump\          ← -RepoRoot
  .git\
  Конфигурация\                 ← основная КФ (имя настраивается: -MainConfigRootName)
    Configuration.xml
    Catalogs\…
    Documents\…
  Расширение\                   ← расширение (опционально; -ExtensionRootName)
    Configuration.xml
    …
```

Имена `Конфигурация` и `Расширение` — **значения по умолчанию**. Если в вашем git другие имена папок, задайте `-MainConfigRootName` / `-ExtensionRootName` (и в UI / `user.settings.json`).

После sync в **DestRoot**:

```
D:\Work\ConfigDumpOut\          ← -DestRoot
  Конфигурация\                 ← -SourceDir для Load обычно указывает сюда
  Расширение\                   ← подхватывается Load автоматически, если папка непустая
  sync-manifest.json
```

**Load** берёт основную выгрузку из `-SourceDir`. Расширение ищет так (первый подходящий вариант):

1. явный `-ExtensionSourceDir`;
2. иначе соседняя папка `-ExtensionRootName` рядом с `-SourceDir` (по умолчанию `..\Расширение`);
3. отключить автозагрузку: `-NoAutoExtension` или пустой `-ExtensionRootName` (без `-ExtensionSourceDir`).

Имя расширения для ключа конфигуратора `-Extension` берётся из `-ExtensionName` или из `Configuration.xml` → `Properties/Name`.

---

## Состав пакета

```
scripts/
  Sync-ConfigDump.ps1                  # sync: git → DestRoot
  Load-ConfigurationFromFiles.ps1      # load: DestRoot → ИБ (+ .cf/.cfe)
  Normalize-ConfigurationDump.ps1      # нормализация / заглушки
  Start-ConfigDumpUi.ps1               # UI из консоли
  Start-ConfigDumpUi.cmd               # UI без чёрного окна
  Start-ConfigDumpUi.Boot.ps1          # бутстрап STA
  Start-ConfigDumpUi.Host.ps1          # логика окна
  Repair-ExtensionConfigurationRoot.ps1
  Invoke-RepairExtensionRoot.ps1
  SyntheticMetadataStubs.ps1
  sync_configdump.py                   # Python-вход sync
  metadata_checks.py
  stub_dependency_scan.py
  lib/
    powershell/                        # модуль ConfigDump
    python/configdump/
    ui/
      MainWindow.xaml
      user.settings.example.json       # образец → user.settings.json
      user.settings.json               # локальный, в .gitignore
```

---

## Установка

1. Склонируйте или скопируйте репозиторий ConfigDump, например в `C:\tools\ConfigDump`.
2. Убедитесь, что есть отдельный **git-репозиторий выгрузки** 1С (`RepoRoot`) с папкой основной конфигурации.
3. Подготовьте пустой (или существующий) **DestRoot** для фрагмента, например `D:\Work\ConfigDumpOut`.
4. Проверьте `python` и путь к `1cv8.exe` (см. [Требования](#требования)).
5. Для UI (необязательно):
   - скопируйте `scripts\lib\ui\user.settings.example.json` → `scripts\lib\ui\user.settings.json`;
   - пропишите свои `PathTo1C`, `InfobasePath`, `RepoRoot`, `DestRoot`, `SourceDir`, имена корней и т. д.;
   - `user.settings.json` **не коммитьте** (уже в `.gitignore`).

> Только CLI: `user.settings.json` не нужен — всё передаётся параметрами.

---

## Быстрый старт

Цикл «изменил XML в git → загрузил в базу»:

```powershell
cd C:\tools\ConfigDump\scripts

# 1) Незафиксированные изменения из рабочей копии → рабочий фрагмент
.\Sync-ConfigDump.ps1 -Source WorkingTree `
    -RepoRoot "C:\repos\MyConfigDump" `
    -DestRoot "D:\Work\ConfigDumpOut"

# 2) Фрагмент → файловая ИБ + выгрузка .cf (и .cfe, если есть папка расширения)
.\Load-ConfigurationFromFiles.ps1 `
    -PathTo1C "C:\Program Files\1cv8\8.3\bin\1cv8.exe" `
    -InfobasePath "C:\Bases\DemoBase" `
    -SourceDir "D:\Work\ConfigDumpOut\Конфигурация"
```

Через окно:

```powershell
.\Start-ConfigDumpUi.ps1
# или двойной клик по Start-ConfigDumpUi.cmd
```

В UI сначала заполните вкладку **Настройки** (или импортируйте `user.settings.json`), затем на **Команды** выберите «Синхронизация из рабочей копии» → «Загрузка в конфигуратор».

---

## Скрипты и их параметры

### Sync-ConfigDump.ps1

Копирует выгрузку из git в `DestRoot`. Реализация — Python (`configdump.sync` / `sync_configdump.py`).

| Параметр | По умолчанию | Назначение |
|---|---|---|
| `-Mode` | `Incremental` | `Incremental` — объекты из diff; `FullTree` — полная замена содержимого корней |
| `-Source` | `Commit` | `Commit` — снимок коммита; `WorkingTree` — незафиксированное относительно `HEAD` (+ untracked) |
| `-RepoRoot` | авто* | Корень git с выгрузкой. *Авто только если toolkit лежит **внутри** репо выгрузки (есть `.git` и папка `-MainConfigRootName`). Иначе **обязателен** |
| `-DestRoot` | — | **Обязателен.** Куда копировать (`Конфигурация` / `Расширение` внутри) |
| `-MainConfigRootName` | `Конфигурация` | Имя каталога основной выгрузки в git и в DestRoot |
| `-ExtensionRootName` | `Расширение` | Имя каталога расширения. **Пустая строка** — sync только основной КФ |
| `-Commit` | `HEAD` | Для `-Source Commit` |
| `-BatchSize` | `40` | Путей за один `git archive` / копирование (лимит длины командной строки Windows) |
| `-NoPullDeps` | выкл. | Не добирать зависимости после incremental |
| `-DepsGitFallback` | выкл. | Если после заглушек ссылка ещё «висячая» — копировать объект из git; лог `pull-deps-git-fallback.log` |
| `-NoStripFormCommands` | выкл. | Не чистить узлы `Command` в формах вне списка изменений |
| `-NoSyncManifest` | выкл. | Не вести `sync-manifest.json` |
| `-Python` | `python` | Интерпретатор |

**Incremental:** список изменённых файлов → целые объекты метаданных (`Тип/Имя.xml` + `Тип/Имя/`). Перед копированием очищается **содержимое** корней в `DestRoot` (сами папки остаются). Затем (если не `-NoPullDeps`) — MainTable для динамических списков, синтетические заглушки, при необходимости добор из git.

**FullTree:** очищает содержимое настроенных корней и выкладывает их целиком. Каталог основной КФ **обязателен** в источнике; каталог расширения, если его нет в git/на диске, **пропускается** (не ошибка).

Эквивалент на Python:

```powershell
python .\sync_configdump.py --mode incremental --source working-tree `
    --repo "C:\repos\MyConfigDump" --dest "D:\Work\ConfigDumpOut"
```

### Load-ConfigurationFromFiles.ps1

Пакетный DESIGNER: `/LoadConfigFromFiles` → `/DumpCfg` (`.cf`). Если найдено расширение — то же с `-Extension` и `.cfe`.

**Перед полной загрузкой из `-SourceDir`** (не для `-Files`/`-ListFile`/`-ArchivePath`):

1. подсчёт пропусков (`check-dependencies`);
2. при необходимости `Normalize-ConfigurationDump -EnsureDependencyStubs`;
3. строгая проверка (`check-dependencies --strict`).

| Параметр | Назначение |
|---|---|
| `-PathTo1C` | Полный путь к `1cv8.exe` |
| `-InfobasePath` | Файловая ИБ (`/F`). Пусто — только `/S` |
| `-ServerConnection` | Клиент-серверная ИБ (`/S`), напр. `srv\ib` |
| `-SourceDir` | Каталог основной выгрузки (`Configuration.xml` в корне) |
| `-ArchivePath` | ZIP вместо каталога (`-Archive`) |
| `-MainConfigRootName` | Имя каталога основной КФ (поиск эталонов; по умолчанию `Конфигурация`) |
| `-ExtensionRootName` | Имя **соседней** папки расширения (по умолчанию `Расширение`). Пусто — не искать соседа |
| `-ExtensionSourceDir` | Явный каталог расширения (приоритетнее соседней папки) |
| `-ExtensionName` | Имя для `-Extension` у платформы; пусто — из `Configuration.xml` |
| `-NoAutoExtension` | Не загружать расширение автоматически |
| `-AllExtensions` | Ключ платформы `-AllExtensions`; автозагрузка соседнего расширения отключается |
| `-Files` / `-ListFile` | Частичная загрузка (`-files` / `-listFile`) |
| `-Format` | `Hierarchical` или `Plain` (для частичной) |
| `-UpdateConfigDumpInfo` | `-updateConfigDumpInfo` (если поддерживает платформа) |
| `-NoCheck` | `-NoCheck` у конфигуратора (осторожно) |
| `-LogFile` | Протокол `/Out`; пусто — рядом с журналом сессии |
| `-KeepParentConfigurations` | Не удалять `Configuration.ParentConfigurations(.bin)` |
| `-KeepConfigDumpInfo` | Не удалять `ConfigDumpInfo.xml` |
| `-Visible` | Показать окно конфигуратора |
| `-NormalizeFirst` | Сначала `Normalize-ConfigurationDump` для `-SourceDir` |
| `-EnsureDependencyStubs` | Вместе с `-NormalizeFirst` — заглушки |
| `-ReferenceConfigurationRoot` | Эталон полной выгрузки для заглушек Document/Catalog |
| `-MainConfigurationReferenceRoot` | Эталон основной КФ при подготовке расширения |
| `-UpdateDatabaseCfg` | После загрузки — `/UpdateDBCfg` (и для расширения) |
| `-SkipDependencyChecks` | Без Python-проверок и автозаглушек |
| `-NoAutoDependencyStubs` | Только strict-проверка, без автозаглушек |
| `-PythonPath` | Интерпретатор для `metadata_checks.py` |
| `-DumpCfgOutPath` | Путь к `.cf` |
| `-DumpCfgUniqueName` | Суффикс даты-времени у `.cf`/`.cfe` |
| `-SessionLogPath` | Журнал сессии UTF-8 BOM; пусто — `%TEMP%\configdump-load-session.log` |
| `-NoSessionLog` | Без файла журнала сессии |

Устаревшие (на поведение не влияют): `-ValidateMetadataRefs`, `-EnsureDependenciesIfMissing`.

### Normalize-ConfigurationDump.ps1

Раскладывает объекты по каталогам типов и перезаписывает `Configuration.xml` актуальным `ChildObjects`. Нужен, если нет `Configuration.xml` или список объектов устарел.

| Параметр | Назначение |
|---|---|
| `-DumpRoot` | Корень выгрузки |
| `-ConfigName` / `-ConfigSynonym` | `Name` / синоним в `Configuration.xml` |
| `-CompatibilityMode` | Напр. `Version8_3_27` |
| `-SkipMove` | Только перезаписать `Configuration.xml` |
| `-EnsureDependencyStubs` | Минимальные заглушки по ссылкам (каскад, по умолчанию 3 раунда) |
| `-DependencyStubsOnly` | Только заглушки (так вызывает sync) |
| `-DependencyStubCascadeMaxRounds` | 1–20, по умолчанию 3 |
| `-RepairDocumentRegisterRecordsOnly` | `RegisterRecords` документов по эталону |
| `-RepairExtensionFormsOnly` | Починить `Form.xml` расширения и выйти |
| `-AsConfigurationExtension` | Теги расширения в корне; для папки `-ExtensionRootName` включается само |
| `-MainConfigRootName` / `-ExtensionRootName` | Имена соседних корней при автоопределении расширения |
| `-ReferenceConfigurationRoot` | Эталон полной выгрузки |
| `-MainConfigurationReferenceRoot` | Эталон основной КФ |
| `-ForceNewConfigurationIdentity` | Не сохранять uuid/InternalInfo расширения |
| `-SkipRepairExtensionFormsForFileLoad` | Не чинить формы расширения |
| `-SkipRepairExtensionAdoptedTypesFromMain` | Не подставлять Type у Adopted из основной КФ |
| `-PythonPath` | Для сканера заглушек |

### Служебные скрипты

- **Repair-ExtensionConfigurationRoot.ps1** / **Invoke-RepairExtensionRoot.ps1** — обязательные теги корня расширения; обычно вызываются из Load автоматически.
- **SyntheticMetadataStubs.ps1** — совместимый dot-source заглушек.

---

## Окно (UI)

```powershell
.\Start-ConfigDumpUi.ps1        # консоль сразу свободна
.\Start-ConfigDumpUi.cmd        # без чёрного окна
```

- Вкладка **Команды** — те же операции, что CLI (основные помечены ★).
- **Настройки** — сохраняются в `scripts\lib\ui\user.settings.json`.
- **Журнал** — stdout/stderr запускаемого `.ps1` в реальном времени.

Чтобы отключить автопоиск расширения в UI: очистите `ExtensionRootName` (пустая строка **передаётся** в скрипт) или включите `NoAutoExtension` / укажите другой `ExtensionSourceDir`.

Окно только собирает командную строку и запускает те же скрипты — логику 1С не меняет.

---

## Как это работает

1. **Sync** — объекты из diff (или полное дерево) → `DestRoot`; корни очищаются от прошлого содержимого.
2. **Добор зависимостей** — MainTable динамических списков, синтетические заглушки, опционально git-fallback.
3. **Normalize** — актуальный `Configuration.xml` / `ChildObjects`.
4. **Проверки** — ссылки `cfg:*`, `xr:Ref`, `MDObjectRef`, `QueryText`, `style:*` и namespace вида `d5p1:`.
5. **Load** — `/LoadConfigFromFiles` + `/DumpCfg`; при наличии расширения — то же для `.cfe`.

### Частичная загрузка

`-Files` / `-ListFile` + `-Format` загружают только указанные объекты в ИБ, где конфигурация уже полная. Полный `FullTree` для этого обычно не нужен.

---

## Типовые сценарии

### Только основная конфигурация (без расширения)

```powershell
.\Sync-ConfigDump.ps1 -Source WorkingTree `
    -RepoRoot "C:\repos\MyConfigDump" -DestRoot "D:\Work\ConfigDumpOut" `
    -ExtensionRootName ""

.\Load-ConfigurationFromFiles.ps1 `
    -PathTo1C "C:\Program Files\1cv8\8.3\bin\1cv8.exe" `
    -InfobasePath "C:\Bases\DemoBase" `
    -SourceDir "D:\Work\ConfigDumpOut\Конфигурация" `
    -NoAutoExtension
```

### Свои имена каталогов в git

```powershell
.\Sync-ConfigDump.ps1 -RepoRoot "C:\repos\MyConfigDump" -DestRoot "D:\Work\ConfigDumpOut" `
    -MainConfigRootName "MainCfg" -ExtensionRootName "MyExt"

.\Load-ConfigurationFromFiles.ps1 `
    -PathTo1C "C:\Program Files\1cv8\8.3\bin\1cv8.exe" `
    -InfobasePath "C:\Bases\DemoBase" `
    -SourceDir "D:\Work\ConfigDumpOut\MainCfg" `
    -MainConfigRootName "MainCfg" -ExtensionRootName "MyExt"
```

### Явный каталог расширения

```powershell
.\Load-ConfigurationFromFiles.ps1 `
    -PathTo1C "C:\Program Files\1cv8\8.3\bin\1cv8.exe" `
    -InfobasePath "C:\Bases\DemoBase" `
    -SourceDir "D:\Work\ConfigDumpOut\Конфигурация" `
    -ExtensionSourceDir "D:\Work\OtherPlace\MyExtDump" `
    -ExtensionName "MyExtension"
```

### Изменения из рабочей копии

```powershell
.\Sync-ConfigDump.ps1 -Source WorkingTree `
    -RepoRoot "C:\repos\MyConfigDump" -DestRoot "D:\Work\ConfigDumpOut"
.\Load-ConfigurationFromFiles.ps1 `
    -PathTo1C "C:\Program Files\1cv8\8.3\bin\1cv8.exe" `
    -InfobasePath "C:\Bases\DemoBase" `
    -SourceDir "D:\Work\ConfigDumpOut\Конфигурация"
```

### Конкретный коммит

```powershell
.\Sync-ConfigDump.ps1 -Source Commit -Commit "a1b2c3d" `
    -RepoRoot "C:\repos\MyConfigDump" -DestRoot "D:\Work\ConfigDumpOut"
```

### Полное дерево (фрагмент «не собирается»)

```powershell
.\Sync-ConfigDump.ps1 -Mode FullTree -Source Commit `
    -RepoRoot "C:\repos\MyConfigDump" -DestRoot "D:\Work\ConfigDumpOut"
```

### Загрузка с обновлением структуры БД

```powershell
.\Load-ConfigurationFromFiles.ps1 `
    -PathTo1C "C:\Program Files\1cv8\8.3\bin\1cv8.exe" `
    -SourceDir "D:\Work\ConfigDumpOut\Конфигурация" `
    -InfobasePath "C:\Bases\DemoBase" -UpdateDatabaseCfg
```

### Только нормализация

```powershell
.\Normalize-ConfigurationDump.ps1 -DumpRoot "D:\Work\ConfigDumpOut\Конфигурация" `
    -ConfigName "MyFragment" -CompatibilityMode "Version8_3_27"
```

---

## Устранение неполадок

| Симптом | Что сделать |
|---|---|
| `Укажите -RepoRoot` | Задайте корень git-репозитория **выгрузки** (не каталог toolkit), либо положите toolkit внутрь репо, где есть папка основной КФ |
| `FullTree: каталог расширения … отсутствует — пропуск` | Это не ошибка: в источнике нет папки расширения. Для sync только основной КФ можно сразу `-ExtensionRootName ""` |
| `Код выхода: 1`, в логе `Неизвестное имя типа` | Не хватает объектов в `Configuration.xml`. `-DepsGitFallback`, заглушки (`Normalize -EnsureDependencyStubs`), проверьте префикс `cfg:` / `d5p1:` |
| `Задано одинаковое имя для реквизита и табличной части` | Обновите `metadata_checks.py` (учёт имён `TabularSection`) |
| `Загрузка не должна менять принадлежность…` | Файлы поддержки в корне; по умолчанию удаляются. Оставить: `-KeepParentConfigurations` |
| `Не найден Configuration.xml` | `Normalize-ConfigurationDump.ps1 -DumpRoot "<каталог>"` |
| Расширение не загрузилось | Проверьте соседнюю папку / `-ExtensionSourceDir`, что папка непустая; `-ExtensionName` или `Properties/Name` в XML; не включён ли `-NoAutoExtension` / `-AllExtensions` |
| Кракозябры в консоли | Запуск из Windows PowerShell 5.1, не из `cmd` |
| `python не найден` | Полный путь в `-Python` / `-PythonPath` |
| WorkingTree «пустой» | `-RepoRoot` указывает на `.git`; изменения реально незафиксированы и лежат под корнями выгрузки |
| Файл `.cf` занят (ошибка 32) | `-DumpCfgUniqueName` или другой `-DumpCfgOutPath` |

Журналы: `-SessionLogPath` (по умолчанию в `%TEMP%`) и `/Out` (`-LogFile`). Часть сообщений платформы бывает только в модальном окне — смотрите оба журнала и при необходимости `-Visible`.

---

## Структура DestRoot после sync

```
<DestRoot>/
  <MainConfigRootName>/     # по умолчанию Конфигурация
    Configuration.xml
    Catalogs/<Имя>.xml + <Имя>/
    Documents/…
  <ExtensionRootName>/      # по умолчанию Расширение; может отсутствовать
    Configuration.xml
    …
  sync-manifest.json        # если не -NoSyncManifest
  pull-deps-git-fallback.log  # если использовали -DepsGitFallback
```

---

## Лицензия

MIT — см. [LICENSE](LICENSE).
