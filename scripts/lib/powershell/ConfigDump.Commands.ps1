# Каталог команд UI: описания, параметры, привязка к CLI. Запуск — те же .ps1, что в консоли.

Set-StrictMode -Version Latest

function New-ConfigDumpUiParam {
    param(
        [Parameter(Mandatory = $true)][string] $Name,
        [Parameter(Mandatory = $true)][string] $Kind,
        [Parameter(Mandatory = $true)][string] $Title,
        [Parameter(Mandatory = $true)][string] $Description,
        [string] $SettingKey = '',
        [string[]] $Choices = @(),
        [switch] $AllowEmpty
    )
    if ([string]::IsNullOrWhiteSpace($SettingKey)) { $SettingKey = $Name }
    [pscustomobject]@{
        Name        = $Name
        Kind        = $Kind
        Title       = $Title
        Description = $Description
        SettingKey  = $SettingKey
        Choices     = $Choices
        AllowEmpty  = [bool]$AllowEmpty
    }
}

function Get-ConfigDumpSyncParameterSet {
    param([switch] $IncludeModeAndSource)
    $list = New-Object System.Collections.Generic.List[object]
    if ($IncludeModeAndSource) {
        $list.Add((New-ConfigDumpUiParam -Name 'Mode' -Kind 'choice' -Title 'Режим' -Description 'Incremental: объекты из diff. FullTree: полная замена корней (основная КФ обязательна; расширение — если есть в источнике).' -Choices @('Incremental', 'FullTree'))) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'Source' -Kind 'choice' -Title 'Источник' -Description 'Commit: снимок git (как раньше). WorkingTree: незафиксированные изменения относительно HEAD, копирование с диска.' -Choices @('Commit', 'WorkingTree'))) | Out-Null
    }
    $list.Add((New-ConfigDumpUiParam -Name 'DestRoot' -Kind 'pathDir' -Title 'Каталог назначения' -Description 'Рабочий каталог фрагмента. Внутри появятся каталоги MainConfigRootName и ExtensionRootName.')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'RepoRoot' -Kind 'pathDir' -Title 'Корень репозитория' -Description 'Git-репозиторий с выгрузкой (.git + MainConfigRootName). Пусто — только если toolkit лежит внутри такого репо.' -AllowEmpty)) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'MainConfigRootName' -Kind 'string' -Title 'Каталог основной КФ' -Description 'Имя корневой папки основной выгрузки (по умолчанию Конфигурация).')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'ExtensionRootName' -Kind 'string' -Title 'Каталог расширения' -Description 'Имя корневой папки расширения (по умолчанию Расширение). Пусто — только основная КФ.' -AllowEmpty)) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'Commit' -Kind 'string' -Title 'Коммит' -Description 'Указатель снимка (HEAD или хеш). При источнике WorkingTree для копирования не используется.')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'BatchSize' -Kind 'int' -Title 'Размер пакета' -Description 'Число путей за один вызов git archive / копирования (лимит длины командной строки Windows).')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'Python' -Kind 'string' -Title 'Python' -Description 'Команда запуска интерпретатора для sync_configdump.py.')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'NoPullDeps' -Kind 'switch' -Title 'Не добирать зависимости' -Description 'Не выполнять после incremental синтетические заглушки и добор объектов из репозитория (metadata_checks).')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'DepsGitFallback' -Kind 'switch' -Title 'Добор из git после заглушек' -Description 'Если ссылка всё ещё висячая у «заглушиваемого» типа — скопировать объект из git. Пишет pull-deps-git-fallback.log.')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'NoStripFormCommands' -Kind 'switch' -Title 'Не чистить команды форм' -Description 'Не удалять узлы Command в формах, которые не входили в список изменений.')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'NoSyncManifest' -Kind 'switch' -Title 'Без sync-manifest.json' -Description 'Не вести манифест и не обновлять объекты при пустом diff (manifest refresh).')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'NoClear' -Kind 'switch' -Title 'Не очищать каталог назначения' -Description 'Не удалять корни выгрузки перед сборкой фрагмента. По умолчанию очищаются, иначе остаются объекты прошлых прогонов.')) | Out-Null
    return @($list.ToArray())
}

function Get-ConfigDumpLoadParameterSet {
    param([switch] $Full)
    $list = New-Object System.Collections.Generic.List[object]
    $list.Add((New-ConfigDumpUiParam -Name 'PathTo1C' -Kind 'pathFile' -Title '1cv8.exe' -Description 'Полный путь к конфигуратору платформы.')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'InfobasePath' -Kind 'pathDir' -Title 'Файловая ИБ (/F)' -Description 'Каталог файловой базы. Укажите пустую строку, если нужен только /S.' -AllowEmpty)) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'SourceDir' -Kind 'pathDir' -Title 'Каталог выгрузки' -Description 'Иерархическая выгрузка основной КФ (Configuration.xml). Соседняя папка ExtensionRootName или ExtensionSourceDir загрузится как расширение.')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'ExtensionSourceDir' -Kind 'pathDir' -Title 'Каталог расширения' -Description 'Явный путь к выгрузке расширения. Пусто — искать соседнюю папку ExtensionRootName.' -AllowEmpty)) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'MainConfigRootName' -Kind 'string' -Title 'Имя каталога основной КФ' -Description 'Используется при поиске эталонов рядом с выгрузкой.')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'ExtensionRootName' -Kind 'string' -Title 'Имя соседней папки расширения' -Description 'По умолчанию Расширение. Пусто — не искать автоматически. Должно совпадать с Sync, если расширение ищется по соседу.' -AllowEmpty)) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'ExtensionName' -Kind 'string' -Title 'Имя расширения (-Extension)' -Description 'Имя для ключа конфигуратора. Пусто — Properties/Name из Configuration.xml расширения.' -AllowEmpty)) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'UpdateDatabaseCfg' -Kind 'switch' -Title 'Обновить конфигурацию БД' -Description 'После успешной загрузки выполнить /UpdateDBCfg (и для расширения, если оно загружалось).')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'DumpCfgUniqueName' -Kind 'switch' -Title 'Уникальные имена .cf/.cfe' -Description 'Суффикс даты-времени, чтобы не перезаписывать занятый файл выгрузки.')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'ConvertDumpFormat' -Kind 'switch' -Title 'Конвертировать формат XML (эксперимент)' -Description 'Экспериментальная функция, по умолчанию выключена. Привести выгрузку к формату платформы из PathTo1C. Без флажка грузится свой формат, convert не запускается. То же — настройка ConvertDumpFormat=false.' -SettingKey 'ConvertDumpFormat')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'NormalizeFirst' -Kind 'switch' -Title 'Сначала нормализация' -Description 'Перед загрузкой вызвать Normalize-ConfigurationDump для SourceDir (бессмысленно с архивом).')) | Out-Null
    $list.Add((New-ConfigDumpUiParam -Name 'Visible' -Kind 'switch' -Title 'Показать окно конфигуратора' -Description 'Передать /Visible (иначе пакетный режим без окна).')) | Out-Null
    if ($Full) {
        $list.Add((New-ConfigDumpUiParam -Name 'NoAutoExtension' -Kind 'switch' -Title 'Без автозагрузки расширения' -Description 'Не загружать расширение ни по ExtensionSourceDir, ни по соседней папке.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'ServerConnection' -Kind 'string' -Title 'Серверная ИБ (/S)' -Description 'Строка srv\ib. Можно вместе с /F или вместо него.' -AllowEmpty)) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'ArchivePath' -Kind 'pathFile' -Title 'ZIP-архив' -Description 'Источник -Archive вместо каталога. Не сочетается с SourceDir и с частичной загрузкой.' -AllowEmpty)) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'AllExtensions' -Kind 'switch' -Title 'Все расширения' -Description 'Ключ -AllExtensions. Автозагрузка каталога расширения при этом отключается.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'Files' -Kind 'string' -Title 'Файлы частичной загрузки' -Description 'Список путей через запятую для -files. Задаёт частичную загрузку; Format обязателен логикой скрипта.' -AllowEmpty)) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'ListFile' -Kind 'pathFile' -Title 'Файл списка (-listFile)' -Description 'UTF-8, по одному пути на строку. Частичная загрузка.' -AllowEmpty)) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'Format' -Kind 'choice' -Title 'Формат файлов' -Description 'Hierarchical или Plain — для частичной загрузки (-Files / -ListFile).' -Choices @('Hierarchical', 'Plain'))) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'UpdateConfigDumpInfo' -Kind 'switch' -Title '-updateConfigDumpInfo' -Description 'Передать платформе, если ваша версия поддерживает ключ.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'NoCheck' -Kind 'switch' -Title '-NoCheck' -Description 'Загрузка без проверки метаданных конфигуратором. Осторожно: можно получить неконсистентную ИБ.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'LogFile' -Kind 'pathFile' -Title 'Протокол /Out' -Description 'Пусто — файл рядом с журналом сессии. Не все сообщения платформы попадают в /Out.' -AllowEmpty)) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'KeepParentConfigurations' -Kind 'switch' -Title 'Сохранить файлы поддержки' -Description 'Не удалять Configuration.ParentConfigurations(.bin) из корня выгрузки.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'KeepConfigDumpInfo' -Kind 'switch' -Title 'Сохранить ConfigDumpInfo.xml' -Description 'По умолчанию файл удаляется перед загрузкой.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'EnsureDependencyStubs' -Kind 'switch' -Title 'Заглушки при ранней нормализации' -Description 'Вместе с NormalizeFirst передать -EnsureDependencyStubs в Normalize.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'ReferenceConfigurationRoot' -Kind 'pathDir' -Title 'Эталон полной выгрузки' -Description 'Для заглушек Document/Catalog (табличные части, реквизиты). Пусто — каталог репозитория.' -AllowEmpty)) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'MainConfigurationReferenceRoot' -Kind 'pathDir' -Title 'Эталон основной КФ' -Description 'Для расширения: объединение ChildObjects и второй эталон. Пусто — соседний MainConfigRootName.' -AllowEmpty)) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'SkipDependencyChecks' -Kind 'switch' -Title 'Без проверки зависимостей' -Description 'Не выполнять Python check-dependencies и автозаглушки перед конфигуратором.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'SkipFormatRepair' -Kind 'switch' -Title 'Не конвертировать формат' -Description 'Отменяет экспериментальный -ConvertDumpFormat целиком: и обход дерева, и приведение копий из эталона. Без -ConvertDumpFormat конвертация и так не выполняется.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'NoAutoDependencyStubs' -Kind 'switch' -Title 'Без автозаглушек' -Description 'Только строгая проверка зависимостей, без Normalize -EnsureDependencyStubs при пропусках.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'ValidateMetadataRefs' -Kind 'switch' -Title 'ValidateMetadataRefs (устарело)' -Description 'Сохранён для совместимости командной строки, на поведение не влияет.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'EnsureDependenciesIfMissing' -Kind 'switch' -Title 'EnsureDependenciesIfMissing (устарело)' -Description 'Сохранён для совместимости, на поведение не влияет (заглушки и так по умолчанию).')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'PythonPath' -Kind 'string' -Title 'Python проверок' -Description 'Интерпретатор для metadata_checks.py.' -SettingKey 'PythonPath')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'DumpCfgOutPath' -Kind 'pathFile' -Title 'Путь .cf' -Description 'Полный путь выгрузки основной конфигурации. Пусто — рядом с каталогом выгрузки.' -AllowEmpty)) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'SessionLogPath' -Kind 'pathFile' -Title 'Журнал сессии' -Description 'Текстовый журнал (UTF-8 BOM). Пусто — %TEMP%\configdump-load-session.log.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'NoSessionLog' -Kind 'switch' -Title 'Не вести журнал сессии' -Description 'Только вывод в консоль (в UI — в окно журнала процесса).')) | Out-Null
    }
    return @($list.ToArray())
}

function Get-ConfigDumpNormalizeParameterSet {
    param([string] $Preset = '')
    $list = New-Object System.Collections.Generic.List[object]
    $list.Add((New-ConfigDumpUiParam -Name 'DumpRoot' -Kind 'pathDir' -Title 'Корень выгрузки' -Description 'Каталог фрагмента иерархической выгрузки (корень с Configuration.xml).')) | Out-Null
    if ($Preset -eq 'full' -or $Preset -eq '') {
        $list.Add((New-ConfigDumpUiParam -Name 'ConfigName' -Kind 'string' -Title 'Имя конфигурации' -Description 'Name в генерируемом Configuration.xml.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'ConfigSynonym' -Kind 'string' -Title 'Синоним' -Description 'Одна строка ru в Properties.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'CompatibilityMode' -Kind 'string' -Title 'Режим совместимости' -Description 'Значение Properties CompatibilityMode; пусто — из целевой платформы / формата.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'SkipMove' -Kind 'switch' -Title 'Не переносить файлы' -Description 'Только записать Configuration.xml по текущему расположению объектов.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'EnsureDependencyStubs' -Kind 'switch' -Title 'Синтетические заглушки' -Description 'Создать минимальные *.xml для ссылок cfg:* / xr:Ref, которых нет в выгрузке (каскад раундов).')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'DependencyStubsOnly' -Kind 'switch' -Title 'Только заглушки' -Description 'Заглушки без переноса объектов. ChildObjects в Configuration.xml пересобирается по файлам на диске; Properties и uuid корня не меняются. Так вызывает синхронизация (pull-deps).')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'RepairDocumentRegisterRecordsOnly' -Kind 'switch' -Title 'Только движения документов' -Description 'Восстановить RegisterRecords в Document.xml по эталону (регистры, уже есть во фрагменте).')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'RepairExtensionFormsOnly' -Kind 'switch' -Title 'Только формы расширения' -Description 'Починить Form.xml расширения для загрузки из файлов (команды, стили) и выйти.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'AsConfigurationExtension' -Kind 'switch' -Title 'Как расширение' -Description 'Записать в корень ObjectBelonging / ConfigurationExtensionPurpose / KeepMapping. Для папки ExtensionRootName включается само.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'MainConfigRootName' -Kind 'string' -Title 'Имя каталога основной КФ' -Description 'Соседний эталон для расширения.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'ExtensionRootName' -Kind 'string' -Title 'Имя каталога расширения' -Description 'При совпадении с именем DumpRoot включается режим расширения.' -AllowEmpty)) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'ForceNewConfigurationIdentity' -Kind 'switch' -Title 'Новая идентичность корня' -Description 'Не сохранять uuid/InternalInfo расширения — новый корень. Только если намеренно поднимаете другой корень.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'SkipRepairExtensionFormsForFileLoad' -Kind 'switch' -Title 'Не чинить формы расширения' -Description 'Не выполнять постобработку Form.xml (style, типовые команды).')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'SkipRepairExtensionAdoptedTypesFromMain' -Kind 'switch' -Title 'Не подставлять типы Adopted' -Description 'Не копировать блоки Type у реквизитов Adopted из основной выгрузки.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'ReferenceConfigurationRoot' -Kind 'pathDir' -Title 'Эталон' -Description 'Полная выгрузка для табличных частей и реквизитов заглушек.' -AllowEmpty)) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'MainConfigurationReferenceRoot' -Kind 'pathDir' -Title 'Эталон основной КФ' -Description 'Второй эталон для расширения.' -AllowEmpty)) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'DependencyStubCascadeMaxRounds' -Kind 'int' -Title 'Раундов каскада' -Description 'Сколько проходов заглушек (1–20, по умолчанию 3).')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'DumpFormatVersion' -Kind 'string' -Title 'Версия формата XML' -Description 'MetaDataObject/@version для генерации. Пусто — из PathTo1C, иначе из штампов файлов, иначе значение по умолчанию.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'PathTo1C' -Kind 'pathFile' -Title '1cv8.exe' -Description 'Если версия формата пуста, формат берётся из релиза платформы в этом пути.')) | Out-Null
        $list.Add((New-ConfigDumpUiParam -Name 'PythonPath' -Kind 'string' -Title 'Python сканера заглушек' -Description 'Для stub_dependency_scan.py.')) | Out-Null
    }
    return @($list.ToArray())
}

function Get-ConfigDumpCommandCatalog {
    [CmdletBinding()]
    param()
    $syncSwitches = @('NoPullDeps', 'DepsGitFallback', 'NoStripFormCommands', 'NoSyncManifest', 'NoClear')
    $loadSwitches = @(
        'AllExtensions', 'UpdateConfigDumpInfo', 'NoCheck', 'KeepParentConfigurations', 'KeepConfigDumpInfo',
        'Visible', 'NormalizeFirst', 'EnsureDependencyStubs', 'UpdateDatabaseCfg', 'ValidateMetadataRefs',
        'SkipDependencyChecks', 'ConvertDumpFormat', 'SkipFormatRepair', 'NoAutoDependencyStubs', 'EnsureDependenciesIfMissing', 'DumpCfgUniqueName',
        'NoSessionLog', 'NoAutoExtension'
    )
    $normSwitches = @(
        'SkipMove', 'EnsureDependencyStubs', 'DependencyStubsOnly', 'RepairDocumentRegisterRecordsOnly',
        'AsConfigurationExtension', 'ForceNewConfigurationIdentity', 'SkipRepairExtensionFormsForFileLoad',
        'SkipRepairExtensionAdoptedTypesFromMain', 'RepairExtensionFormsOnly'
    )

    @(
        [pscustomobject]@{
            Id              = 'sync-commit'
            IsPrimary       = $true
            Group           = 'Основные'
            Title           = 'Синхронизация из коммита'
            Description     = 'Копирует в каталог назначения объекты, изменённые в указанном коммите (по умолчанию HEAD). Режим Incremental: целые объекты метаданных, затем при необходимости заглушки и добор зависимостей. Это обычный шаг после git commit.'
            ScriptName      = 'Sync-ConfigDump.ps1'
            SwitchNames     = $syncSwitches
            Locked          = @{ Mode = 'Incremental'; Source = 'Commit' }
            ParamSet        = 'sync'
            Parameters      = @()
        }
        [pscustomobject]@{
            Id              = 'sync-working-tree'
            IsPrimary       = $true
            Group           = 'Основные'
            Title           = 'Синхронизация из рабочей копии'
            Description     = 'То же Incremental, но источник — незафиксированные изменения относительно HEAD (отслеживаемые и новые untracked под корнями выгрузки). Копирование с диска, без коммита.'
            ScriptName      = 'Sync-ConfigDump.ps1'
            SwitchNames     = $syncSwitches
            Locked          = @{ Mode = 'Incremental'; Source = 'WorkingTree' }
            ParamSet        = 'sync'
            Parameters      = @()
        }
        [pscustomobject]@{
            Id              = 'load'
            IsPrimary       = $true
            Group           = 'Основные'
            Title           = 'Загрузка в конфигуратор'
            Description     = 'Пакетный DESIGNER: /LoadConfigFromFiles из каталога выгрузки, затем /DumpCfg в .cf. Если рядом непустая Расширение — загрузка расширения и .cfe. Перед загрузкой — проверки зависимостей и автозаглушки (как в консольном скрипте).'
            ScriptName      = 'Load-ConfigurationFromFiles.ps1'
            SwitchNames     = $loadSwitches
            Locked          = @{}
            ParamSet        = 'load'
            Parameters      = @()
        }
        [pscustomobject]@{
            Id              = 'sync-full'
            IsPrimary       = $false
            Group           = 'Синхронизация'
            Title           = 'Синхронизация (все параметры)'
            Description     = 'Полный набор ключей Sync-ConfigDump: режим Incremental/FullTree, источник Commit/WorkingTree и все переключатели добора зависимостей.'
            ScriptName      = 'Sync-ConfigDump.ps1'
            SwitchNames     = $syncSwitches
            Locked          = @{}
            ParamSet        = 'syncFull'
            Parameters      = @()
        }
        [pscustomobject]@{
            Id              = 'load-full'
            IsPrimary       = $false
            Group           = 'Загрузка'
            Title           = 'Загрузка в конфигуратор (все параметры)'
            Description     = 'Все ключи Load-ConfigurationFromFiles: частичная загрузка, архив, поддержка, проверки, выгрузка CF/CFE, журнал.'
            ScriptName      = 'Load-ConfigurationFromFiles.ps1'
            SwitchNames     = $loadSwitches
            Locked          = @{}
            ParamSet        = 'loadFull'
            Parameters      = @()
        }
        [pscustomobject]@{
            Id              = 'normalize'
            IsPrimary       = $false
            Group           = 'Нормализация'
            Title           = 'Нормализация выгрузки'
            Description     = 'Раскладывает объекты по каталогам типов и перезаписывает Configuration.xml только этими объектами. Нужно, если в корне нет Configuration.xml или состав ChildObjects устарел.'
            ScriptName      = 'Normalize-ConfigurationDump.ps1'
            SwitchNames     = $normSwitches
            Locked          = @{}
            ParamSet        = 'normalizeFull'
            Parameters      = @()
        }
        [pscustomobject]@{
            Id              = 'normalize-stubs'
            IsPrimary       = $false
            Group           = 'Нормализация'
            Title           = 'Нормализация + заглушки зависимостей'
            Description     = 'Normalize с -EnsureDependencyStubs: минимальные синтетические объекты для ссылок, которых нет во фрагменте (каскад до 3 раундов по умолчанию).'
            ScriptName      = 'Normalize-ConfigurationDump.ps1'
            SwitchNames     = $normSwitches
            Locked          = @{ EnsureDependencyStubs = $true }
            ParamSet        = 'normalizeFull'
            Parameters      = @()
        }
        [pscustomobject]@{
            Id              = 'normalize-stubs-only'
            IsPrimary       = $false
            Group           = 'Нормализация'
            Title           = 'Только заглушки зависимостей'
            Description     = 'Ключ -DependencyStubsOnly: создать недостающие синтетические объекты и выйти, без переноса. ChildObjects пересобирается по файлам на диске; Properties и uuid корня не меняются. Так делает синхронизация на этапе pull-deps.'
            ScriptName      = 'Normalize-ConfigurationDump.ps1'
            SwitchNames     = $normSwitches
            Locked          = @{ DependencyStubsOnly = $true }
            ParamSet        = 'normalizeFull'
            Parameters      = @()
        }
        [pscustomobject]@{
            Id              = 'normalize-repair-forms'
            IsPrimary       = $false
            Group           = 'Нормализация'
            Title           = 'Починить формы расширения'
            Description     = '-RepairExtensionFormsOnly: команды и стили Form.xml расширения перед /LoadConfigFromFiles. Load вызывает это сам перед загрузкой расширения.'
            ScriptName      = 'Normalize-ConfigurationDump.ps1'
            SwitchNames     = $normSwitches
            Locked          = @{ RepairExtensionFormsOnly = $true }
            ParamSet        = 'normalizeFull'
            Parameters      = @()
        }
        [pscustomobject]@{
            Id              = 'normalize-repair-registers'
            IsPrimary       = $false
            Group           = 'Нормализация'
            Title           = 'Восстановить движения документов'
            Description     = '-RepairDocumentRegisterRecordsOnly: RegisterRecords в Document.xml по эталону, только для регистров, уже присутствующих во фрагменте.'
            ScriptName      = 'Normalize-ConfigurationDump.ps1'
            SwitchNames     = $normSwitches
            Locked          = @{ RepairDocumentRegisterRecordsOnly = $true }
            ParamSet        = 'normalizeFull'
            Parameters      = @()
        }
        [pscustomobject]@{
            Id              = 'repair-extension-root'
            IsPrimary       = $false
            Group           = 'Расширение'
            Title           = 'Теги корня расширения'
            Description     = 'Дописать в Configuration.xml расширения ObjectBelonging=Adopted, ConfigurationExtensionPurpose=Customization и KeepMappingToExtendedConfigurationObjectsByIDs. Load делает это автоматически; команда — для ручного исправления каталога.'
            ScriptName      = 'Invoke-RepairExtensionRoot.ps1'
            SwitchNames     = @('Quiet')
            Locked          = @{}
            ParamSet        = 'repairExt'
            Parameters      = @()
        }
    )
}

function Resolve-ConfigDumpCommandParameters {
    [CmdletBinding()]
    param($Command)
    if ($null -eq $Command) { return }
    if ($null -ne $Command.Parameters -and @($Command.Parameters).Count -gt 0) { return }
    switch ([string]$Command.ParamSet) {
        'sync' { $Command.Parameters = @(Get-ConfigDumpSyncParameterSet) }
        'syncFull' { $Command.Parameters = @(Get-ConfigDumpSyncParameterSet -IncludeModeAndSource) }
        'load' { $Command.Parameters = @(Get-ConfigDumpLoadParameterSet) }
        'loadFull' { $Command.Parameters = @(Get-ConfigDumpLoadParameterSet -Full) }
        'normalizeFull' { $Command.Parameters = @(Get-ConfigDumpNormalizeParameterSet -Preset 'full') }
        'repairExt' {
            $Command.Parameters = @(
                New-ConfigDumpUiParam -Name 'DumpRoot' -Kind 'pathDir' -Title 'Каталог расширения' -Description 'Корень выгрузки расширения (обычно Расширение).'
                New-ConfigDumpUiParam -Name 'Quiet' -Kind 'switch' -Title 'Без лишнего вывода' -Description 'Не писать в консоль, если теги уже были на месте / после записи.'
            )
        }
        default { $Command.Parameters = @() }
    }
}

function Get-ConfigDumpCommandById {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string] $Id)
    $cmd = Get-ConfigDumpCommandCatalog | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    Resolve-ConfigDumpCommandParameters -Command $cmd
    $cmd
}
