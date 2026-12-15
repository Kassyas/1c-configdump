<#.SYNOPSIS
    Пакетный запуск конфигуратора 1С: загрузка основной конфигурации из XML (/LoadConfigFromFiles) и выгрузка .cf;
    если рядом есть непустая папка расширения (имя настраивается, по умолчанию «Расширение») —
    загрузка расширения и выгрузка .cfe (/DumpCfg -Extension).

.DESCRIPTION
    Запускает 1cv8.exe в режиме DESIGNER с ключом /LoadConfigFromFiles. Подходит для полной
    загрузки из каталога иерархической выгрузки (в корне должен быть Configuration.xml) и для
    частичной загрузки (параметры -Files или -ListFile и -Format).

    Перед загрузкой из каталога (-SourceDir) без частичного режима: подсчёт пропусков в
    Configuration.xml (check-dependencies), при необходимости автоматический вызов
    Normalize-ConfigurationDump.ps1 -EnsureDependencyStubs (минимальные заглушки), затем строгая
    проверка (strict). Отключить всю проверку: -SkipDependencyChecks; проверку без автозаглушек:
    -NoAutoDependencyStubs.

    В консоль и журнал сессии выводятся строки [TIMING]: длительность каждого запуска Python
    (metadata_checks), Normalize-ConfigurationDump и каждого процесса конфигуратора (Load/Dump/Update),
    плюс суммарное время проверок до первого /LoadConfigFromFiles и общее время сессии скрипта.

    Если рядом с каталогом выгрузки основной конфигурации (общий родительский каталог) есть непустая
    папка расширения (-ExtensionRootName / -ExtensionSourceDir) и загрузка идёт не из неё самой, после основной
    конфигурации автоматически выполняется загрузка этой выгрузки в расширение: имя расширения берётся из
    -ExtensionName или Configuration.xml (Configuration/Properties/Name), затем при необходимости
    /UpdateDBCfg -Extension и /DumpCfg -Extension в *.cfe (имя файла по умолчанию — имя каталога выгрузки).

    Перед загрузкой «сырого» фрагмента выгрузки имеет смысл выполнить scripts\Normalize-ConfigurationDump.ps1.

    Кодировка файла: UTF-8 с BOM (Windows PowerShell 5.1 и кириллица в путях).

    Синтаксис ключей см. документацию платформы (загрузка из файлов, пакетный режим конфигуратора):
    https://kb.1ci.com/1C_Enterprise_Platform/Guides/Administrator_Guides/1C_Enterprise_8.3.23_Administrator_Guide/Appendix_7._The_parameters_of_the_command_line_to_launch_1C_Enterprise/7.4._Running_Designer_in_batch_mode/7.4.4._Configurations_and_extensions/

    Типичная ошибка при полной загрузке «урезанного» фрагмента: в Form.xml у реквизитов формы в узле
    Type встречаются ссылки cfg:DocumentRef.*, cfg:CatalogRef.* и т.п. Если соответствующего объекта
    метаданных нет в выгрузке (нет в Configuration.xml / ChildObjects), платформа может выдать
    исключение XDTO при чтении файла (часто с формулировкой про свойство Type). Решения: включить в
    выгрузку все нужные типы, выполнить нормализацию с -EnsureDependencyStubs (синтетические минимальные
    *.xml для обнаруженных зависимостей по поддерживаемым типам; в Normalize-ConfigurationDump — каскад заглушек по умолчанию до 3 раундов, см. -DependencyStubCascadeMaxRounds), либо частичную загрузку (-Files / -ListFile)
    в ИБ с полной конфигурацией.

    Для расширения в корневом Configuration.xml должны быть теги ObjectBelonging (Adopted),
    ConfigurationExtensionPurpose (Customization) и KeepMappingToExtendedConfigurationObjectsByIDs;
    Normalize-ConfigurationDump и Repair-ExtensionConfigurationRoot дописывают их при генерации/перед загрузкой.
    Файл ConfigDumpInfo.xml в корне выгрузки перед загрузкой по умолчанию удаляется — сохранить: -KeepConfigDumpInfo.

    Сообщение конфигуратора «Загрузка не должна менять принадлежность основного объекта конфигурации»
    и ряд других формулировок часто связаны с выгрузкой, в которой есть настройки поддержки
    (иерархический формат: файл Configuration.ParentConfigurations.bin; линейный: Configuration.ParentConfigurations).
    Платформа может показать ошибку в модальном окне и не продублировать её в /Out. Перед загрузкой из каталога
    скрипт по умолчанию удаляет эти файлы из корня выгрузки (конфигурация загрузится как без привязки к поддержке
    поставщика в этих данных). Сохранить файлы: -KeepParentConfigurations. См. также ограничения загрузки из XML
    на kb.1ci.com (раздел Loading) и wonderland.v8.1c.ru (ограничения загрузки конфигурации из файлов XML).

.PARAMETER PathTo1C
    Полный путь к 1cv8.exe.

.PARAMETER InfobasePath
    Файловая информационная база (/F). Укажите пустую строку (-InfobasePath ''), если нужен только /S.

.PARAMETER ServerConnection
    Строка подключения клиент-серверной ИБ (/S).

.PARAMETER SourceDir
    Каталог с выгрузкой конфигурации в файлах (иерархический формат). Не используется вместе с -ArchivePath.

.PARAMETER ArchivePath
    ZIP-архив с выгрузкой (-Archive). Не используется вместе с -SourceDir.

.PARAMETER AllExtensions
    Загрузка всех расширений (-AllExtensions). Автозагрузка каталога расширения при этом отключается.

.PARAMETER Files
    Список файлов для частичной загрузки (-files). Каталог в -SourceDir задаёт корень выгрузки.

.PARAMETER ListFile
    Файл со списком путей для частичной загрузки (-listFile), UTF-8, по одному пути на строку.

.PARAMETER Format
    Формат файлов для частичной загрузки: Hierarchical или Plain (-Format). Для полной загрузки не обязателен.

.PARAMETER UpdateConfigDumpInfo
    Передать -updateConfigDumpInfo (если поддерживается вашей версией платформы).

.PARAMETER NoCheck
    Передать -NoCheck (если требуется).

.PARAMETER LogFile
    Протокол /Out. Пустая строка — при загрузке из каталога и включённом SessionLog подставляется
    «…\1cv8_designer_load.log» рядом с журналом сессии (иначе при коде ≠ 0 нет текста ошибки в консоли).
    Не все диагностические сообщения конфигуратора попадают в файл /Out; смотрите также журнал сессии (-SessionLogPath).

.PARAMETER KeepParentConfigurations
    Не удалять из корня каталога выгрузки файлы Configuration.ParentConfigurations.bin и
    Configuration.ParentConfigurations перед загрузкой (по умолчанию удаляются, см. описание выше).

.PARAMETER KeepConfigDumpInfo
    Не удалять из корня каталога выгрузки файл ConfigDumpInfo.xml перед загрузкой (по умолчанию удаляется).

.PARAMETER Visible
    Показать окно конфигуратора.

.PARAMETER NormalizeFirst
    Перед загрузкой вызвать Normalize-ConfigurationDump.ps1 для -SourceDir (бессмысленно с -ArchivePath).

.PARAMETER EnsureDependencyStubs
    При ранней нормализации (-NormalizeFirst) передать в Normalize-ConfigurationDump.ps1 -EnsureDependencyStubs.
    Если проверка зависимостей не отключена, заглушки также создаются автоматически при обнаружении
    пропусков (см. -NoAutoDependencyStubs). Требует -SourceDir.

.PARAMETER MainConfigurationReferenceRoot
    Каталог основной выгрузки для подготовки расширения: второй эталон в Normalize и
    объединение ChildObjects в Python check-dependencies. Если не задан, для каталога расширения
    подставляется соседний каталог с именем -MainConfigRootName.

.PARAMETER ReferenceConfigurationRoot
    Каталог полной выгрузки для -ReferenceConfigurationRoot в Normalize-ConfigurationDump.ps1 (табличные части
    в синтетических Document, реквизиты и ТЧ в Catalog). Если не задан, подставляется соседний каталог
    scripts\..\<MainConfigRootName|ExtensionRootName> по имени каталога выгрузки (если он есть).

.PARAMETER MainConfigRootName
    Имя корневого каталога основной выгрузки (по умолчанию Конфигурация).

.PARAMETER ExtensionRootName
    Имя соседнего каталога расширения относительно -SourceDir (по умолчанию Расширение).
    Пустая строка — не искать расширение автоматически (см. также -ExtensionSourceDir, -NoAutoExtension).

.PARAMETER ExtensionSourceDir
    Явный путь к выгрузке расширения. Имеет приоритет над поиском соседней папки -ExtensionRootName.

.PARAMETER ExtensionName
    Имя расширения для ключа конфигуратора -Extension. Пусто — взять из Configuration.xml (Properties/Name).

.PARAMETER NoAutoExtension
    Не загружать расширение автоматически (ни по -ExtensionSourceDir, ни по соседней папке).

.PARAMETER UpdateDatabaseCfg
    После успешной загрузки выполнить /UpdateDBCfg (обновление структуры БД).

.PARAMETER ValidateMetadataRefs
    Устарело: строгая проверка зависимостей выгрузки (Python check-dependencies --strict) для полной
    загрузки из каталога выполняется всегда. Параметр сохранён для совместимости и не меняет поведение.
    Чтобы отключить проверку, укажите -SkipDependencyChecks.

.PARAMETER SkipDependencyChecks
    Не выполнять проверку и автодобавление заглушек зависимостей перед загрузкой в конфигуратор.
    По умолчанию для полной загрузки из -SourceDir выполняется подсчёт пропусков, при необходимости
    Normalize-ConfigurationDump -EnsureDependencyStubs и strict-проверка (не применяется к частичной
    загрузке и к -ArchivePath).

.PARAMETER ConvertDumpFormat
    Экспериментальная функция, по умолчанию выключена
    (и в user.settings.json ConvertDumpFormat=false): фрагмент грузится в своём формате.
    С ключом XML приводится к формату платформы из PathTo1C перед загрузкой.

.PARAMETER SkipFormatRepair
    Отменяет экспериментальный -ConvertDumpFormat. Без конвертации ключ ничего не меняет.

.PARAMETER NoAutoDependencyStubs
    Не вызывать автоматически Normalize-ConfigurationDump.ps1 -EnsureDependencyStubs при обнаружении
    пропусков; только strict-проверка (как раньше без автозаглушек). Имеет смысл только без
    -SkipDependencyChecks и для полной загрузки из каталога.

.PARAMETER EnsureDependenciesIfMissing
    Устарело: создание заглушек при пропусках выполняется по умолчанию. Параметр сохранён для
    совместимости и не меняет поведение.

.PARAMETER PythonPath
    Команда запуска Python для скриптов тяжелой логики (по умолчанию "python").

.PARAMETER DumpCfgOutPath
    Полный путь к результирующему файлу выгрузки /DumpCfg основной конфигурации (*.cf). Выгрузка расширения
    в .cfe задаётся отдельно (по умолчанию родительский каталог + имя каталога расширения + .cfe).

.PARAMETER DumpCfgUniqueName
    Выгружать оба файла (/DumpCfg основной и расширения) с одинаковым суффиксом даты-времени
    (…_yyyyMMdd_HHmmss.cf и …_yyyyMMdd_HHmmss.cfe), чтобы не перезаписывать занятый файл.

.PARAMETER SessionLogPath
    Полный путь к текстовому журналу сессии (UTF-8 с BOM). Пустая строка — %TEMP%\configdump-load-session.log
    (дописывается, не перезаписывается целиком). Отключить журнал: -NoSessionLog.

.PARAMETER NoSessionLog
    Не вести журнал сессии (только вывод в консоль).

.EXAMPLE
    .\Load-ConfigurationFromFiles.ps1 -SourceDir "D:\Work\ConfigDumpOut\Конфигурация" `
        -InfobasePath "C:\Bases\DemoBase" -PathTo1C "C:\Program Files\1cv8\8.3\bin\1cv8.exe"

.EXAMPLE
    .\Load-ConfigurationFromFiles.ps1 -NormalizeFirst -SourceDir "D:\Work\ConfigDumpOut\Конфигурация" `
        -InfobasePath "C:\Bases\DemoBase"

.EXAMPLE
    # Частичная загрузка одного файла (корень выгрузки + список файлов)
    .\Load-ConfigurationFromFiles.ps1 -SourceDir "D:\CfgDump" -InfobasePath "C:\Bases\DemoBase" `
        -Files @("D:\CfgDump\Catalogs\Номенклатура.xml") -Format Hierarchical

.EXAMPLE
    # Строгая проверка зависимостей выполняется по умолчанию; отключение только при необходимости:
    .\Load-ConfigurationFromFiles.ps1 -SourceDir "D:\Work\ConfigDumpOut\Конфигурация" `
        -InfobasePath "C:\Bases\DemoBase" -SkipDependencyChecks

.EXAMPLE
    # Только strict без автоматических заглушек (ошибка при неполной выгрузке)
    .\Load-ConfigurationFromFiles.ps1 -SourceDir "D:\Work\ConfigDumpOut\Конфигурация" `
        -InfobasePath "C:\Bases\DemoBase" -NoAutoDependencyStubs

.EXAMPLE
    # Соседняя папка расширения (имя — -ExtensionRootName) загрузится автоматически
    .\Load-ConfigurationFromFiles.ps1 -SourceDir "D:\Work\ConfigDumpOut\Конфигурация" `
        -InfobasePath "C:\Bases\DemoBase"

.EXAMPLE
    # Явный каталог расширения и имя в конфигураторе
    .\Load-ConfigurationFromFiles.ps1 -SourceDir "D:\Work\MainCfg" `
        -ExtensionSourceDir "D:\Work\MyExtensionDump" -ExtensionName "MyExtension" `
        -InfobasePath "C:\Bases\DemoBase"
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string] $PathTo1C = "",

    [Parameter(Mandatory = $false)]
    [AllowEmptyString()]
    [string] $InfobasePath = "",

    [Parameter(Mandatory = $false)]
    [AllowEmptyString()]
    [string] $ServerConnection = "",

    [Parameter(Mandatory = $false)]
    [string] $SourceDir = "",

    [Parameter(Mandatory = $false)]
    [string] $ArchivePath = "",

    [switch] $AllExtensions,

    [Parameter(Mandatory = $false)]
    [string[]] $Files = @(),

    [Parameter(Mandatory = $false)]
    [string] $ListFile = "",

    [Parameter(Mandatory = $false)]
    [ValidateSet("Hierarchical", "Plain")]
    [string] $Format = "Hierarchical",

    [switch] $UpdateConfigDumpInfo,

    [switch] $NoCheck,

    [Parameter(Mandatory = $false)]
    [string] $LogFile = "",

    [switch] $KeepParentConfigurations,

    [switch] $KeepConfigDumpInfo,

    [switch] $Visible,

    [switch] $NormalizeFirst,

    [switch] $EnsureDependencyStubs,

    [Parameter(Mandatory = $false)]
    [string] $ReferenceConfigurationRoot = '',

    [Parameter(Mandatory = $false)]
    [string] $MainConfigurationReferenceRoot = '',

    [Parameter(Mandatory = $false)]
    [string] $MainConfigRootName = '',

    [Parameter(Mandatory = $false)]
    [AllowEmptyString()]
    [string] $ExtensionRootName = '',

    [Parameter(Mandatory = $false)]
    [AllowEmptyString()]
    [string] $ExtensionSourceDir = '',

    [Parameter(Mandatory = $false)]
    [AllowEmptyString()]
    [string] $ExtensionName = '',

    [switch] $NoAutoExtension,

    [switch] $UpdateDatabaseCfg,

    [switch] $ValidateMetadataRefs,

    [switch] $SkipDependencyChecks,

    [switch] $ConvertDumpFormat,

    [switch] $SkipFormatRepair,

    [switch] $NoAutoDependencyStubs,

    [switch] $EnsureDependenciesIfMissing,

    [string] $PythonPath = "python",

    [Parameter(Mandatory = $false)]
    [string] $DumpCfgOutPath = "",

    [switch] $DumpCfgUniqueName,

    [Parameter(Mandatory = $false)]
    [string] $SessionLogPath = "",

    [switch] $NoSessionLog
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$moduleManifest = Join-Path -Path $PSScriptRoot -ChildPath 'lib\powershell\ConfigDump.psd1'
Import-Module -Name $moduleManifest -Force

# Незаданные параметры заполняем из user.settings.json (fallback; явные параметры приоритетнее).
# Асимметричные suppress: -ListFile не блокирует SourceDir из JSON; -SourceDir режет ListFile/ArchivePath.
$splat = Merge-ConfigDumpSettingsIntoBoundParameters -BoundParameters $PSBoundParameters -SettingNames @(
    'PathTo1C', 'InfobasePath', 'ServerConnection', 'SourceDir', 'ArchivePath',
    'ListFile', 'Format', 'LogFile', 'ReferenceConfigurationRoot', 'MainConfigurationReferenceRoot',
    'MainConfigRootName', 'ExtensionRootName', 'ExtensionSourceDir', 'ExtensionName',
    'PythonPath', 'DumpCfgOutPath', 'SessionLogPath', 'ConvertDumpFormat'
) -AllowEmptySettings @('ExtensionRootName') `
    -SuppressSettingsWhenBound @{
        SourceDir         = @('ArchivePath', 'ListFile')
        ArchivePath       = @('SourceDir', 'ListFile')
        ListFile          = @('ArchivePath')
        Files             = @('ListFile', 'ArchivePath')
        InfobasePath      = @('ServerConnection')
        ServerConnection  = @('InfobasePath')
    } `
    -PathSettingNames @(
        'PathTo1C', 'InfobasePath', 'SourceDir', 'ArchivePath', 'ListFile', 'LogFile',
        'ReferenceConfigurationRoot', 'MainConfigurationReferenceRoot', 'ExtensionSourceDir',
        'DumpCfgOutPath', 'SessionLogPath'
    )

# Полная загрузка из каталога без partial — Format из JSON не нужен.
if (
    $splat.ContainsKey('SourceDir') -and
    -not [string]::IsNullOrWhiteSpace([string]$splat['SourceDir']) -and
    -not $splat.ContainsKey('ListFile') -and
    -not $splat.ContainsKey('Files') -and
    -not $PSBoundParameters.ContainsKey('Format')
) {
    if ($splat.ContainsKey('Format')) { $splat.Remove('Format') }
}

$code = Invoke-LoadConfigurationFromFiles @splat
if ($null -eq $code) { $code = 0 }
exit $code
