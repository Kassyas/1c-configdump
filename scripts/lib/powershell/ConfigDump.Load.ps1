# Модуль загрузки выгрузки в конфигуратор. Точка входа: Invoke-LoadConfigurationFromFiles.
# $PSScriptRoot этого файла — scripts\lib\powershell; рабочие скрипты лежат в scripts.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:ScriptsRoot = [System.IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot -ChildPath '..\..'))

<#.SYNOPSIS
    Пакетный запуск конфигуратора 1С: загрузка основной конфигурации из XML (/LoadConfigFromFiles) и выгрузка .cf;
    если рядом есть непустая папка расширения (имя настраивается) — загрузка расширения и выгрузка .cfe.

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
    папка «Расширение» и загрузка идёт не из неё самой, после основной конфигурации автоматически
    выполняется загрузка этой выгрузки в расширение: имя расширения берётся из Configuration.xml
    (Configuration/Properties/Name), затем при необходимости /UpdateDBCfg -Extension и /DumpCfg -Extension в *.cfe
    (имя файла по умолчанию — имя каталога, обычно Расширение.cfe).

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
    Загрузка всех расширений (-AllExtensions). Автозагрузка каталога «Расширение» при этом отключается.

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
    Каталог основной выгрузки «Конфигурация» для подготовки расширения: второй эталон в Normalize и
    объединение ChildObjects в Python check-dependencies. Если не задан, для соседней папки Расширение
    подставляется родительский каталог Конфигурация.

.PARAMETER ReferenceConfigurationRoot
    Каталог полной выгрузки для -ReferenceConfigurationRoot в Normalize-ConfigurationDump.ps1 (табличные части
    в синтетических Document, реквизиты и ТЧ в Catalog). Если не задан, подставляется соседний каталог
    scripts\..\Конфигурация или ..\Расширение по имени каталога выгрузки (если он есть).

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
    Экспериментальная функция, по умолчанию выключена. Привести XML к формату платформы из PathTo1C
    (штамп version, свойства, mobile, CompatibilityMode) перед /LoadConfigFromFiles.
    Без ключа фрагмент грузится в своём формате, алгоритмы convert не запускаются.
    То же значение можно записать в user.settings.json (ConvertDumpFormat=false).

.PARAMETER SkipFormatRepair
    Отменяет экспериментальный -ConvertDumpFormat целиком: и обход дерева, и приведение копий из эталона.
    Без -ConvertDumpFormat конвертация и так не запускается.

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
    в .cfe задаётся отдельно (по умолчанию родительский каталог + имя папки Расширение.cfe).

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
    # При наличии соседней папки Расширение загрузка расширения и выгрузка .cfe выполняются автоматически
    .\Load-ConfigurationFromFiles.ps1 -SourceDir "D:\Work\ConfigDumpOut\Конфигурация" `
        -InfobasePath "C:\Bases\DemoBase"
#>

function Invoke-LoadConfigurationFromFiles {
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

# До Set-StrictMode и dot-source: иначе при ранней ошибке trap может обратиться к $script:SessionLogFile до присваивания.
$script:SessionLogUtf8Bom = New-Object System.Text.UTF8Encoding $true
$script:SessionLogFile = $null

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# Repair-Extension: Import-Module ConfigDump.RepairExtension (см. корень модуля)

if (-not $NoSessionLog) {
    if ([string]::IsNullOrWhiteSpace($SessionLogPath)) {
        $script:SessionLogFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'configdump-load-session.log'
    }
    else {
        $script:SessionLogFile = [System.IO.Path]::GetFullPath($SessionLogPath)
    }
}

function Ensure-Directory {
    param([string] $LiteralPath)
    if ([string]::IsNullOrWhiteSpace($LiteralPath)) { return }
    if (-not (Test-Path -LiteralPath $LiteralPath -PathType Container)) {
        New-Item -ItemType Directory -Path $LiteralPath -Force | Out-Null
    }
}

function Ensure-ParentDirectoryOfFile {
    param([string] $FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return }
    $parent = Split-Path -Parent -Path $FilePath
    if (-not [string]::IsNullOrWhiteSpace($parent)) {
        Ensure-Directory -LiteralPath $parent
    }
}

if ($script:SessionLogFile) {
    Ensure-ParentDirectoryOfFile -FilePath $script:SessionLogFile
    $sessionHeader = @(
        '========== Load-ConfigurationFromFiles =========='
        ("Время старта: {0:yyyy-MM-dd HH:mm:ss}" -f (Get-Date))
        ("Пользователь: {0}" -f $env:USERNAME)
        ("Компьютер: {0}" -f $env:COMPUTERNAME)
        ("Рабочий каталог: {0}" -f $ExecutionContext.SessionState.Path.CurrentLocation.Path)
        ("Файл журнала: {0}" -f $script:SessionLogFile)
    )
    if ($PSBoundParameters.Count -gt 0) {
        $paramDump = ($PSBoundParameters.GetEnumerator() | Sort-Object Name | ForEach-Object {
            '{0}={1}' -f $_.Key, $_.Value
        }) -join '; '
        $sessionHeader += "Параметры: $paramDump"
    }
    $sessionHeader += ''
    $headerText = ($sessionHeader -join [Environment]::NewLine) + [Environment]::NewLine
    $logExists = (Test-Path -LiteralPath $script:SessionLogFile) -and ((Get-Item -LiteralPath $script:SessionLogFile).Length -gt 0)
    if ($logExists) {
        [System.IO.File]::AppendAllText($script:SessionLogFile, ([Environment]::NewLine + [Environment]::NewLine + $headerText), $script:SessionLogUtf8Bom)
    }
    else {
        [System.IO.File]::WriteAllText($script:SessionLogFile, $headerText, $script:SessionLogUtf8Bom)
    }
    Write-Host ("Журнал сессии: {0}" -f $script:SessionLogFile) -ForegroundColor DarkGray
}

function Write-SessionLogLine {
    param([Parameter(Mandatory = $true)][string] $Text)
    if ([string]::IsNullOrWhiteSpace($script:SessionLogFile)) { return }
    $line = ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Text)
    [System.IO.File]::AppendAllText($script:SessionLogFile, $line + [Environment]::NewLine, $script:SessionLogUtf8Bom)
}

function Write-LogHost {
    param(
        [Parameter(Mandatory = $true)][string] $Message,
        [System.ConsoleColor] $ForegroundColor = [System.ConsoleColor]::Gray
    )
    Write-Host $Message -ForegroundColor $ForegroundColor
    Write-SessionLogLine $Message
}

function Write-LogWarning {
    param([Parameter(Mandatory = $true)][string] $Message)
    Write-Warning $Message
    Write-SessionLogLine ('WARNING: {0}' -f $Message)
}

$script:LoadCfgTotalSw = $null
$script:LoadCfgPreflightSw = $null

function Start-LoadConfigurationTotalTiming {
    if ($null -eq $script:LoadCfgTotalSw) {
        $script:LoadCfgTotalSw = [System.Diagnostics.Stopwatch]::StartNew()
    }
}

function Start-LoadConfigurationPreflightTiming {
    if ($null -eq $script:LoadCfgPreflightSw) {
        $script:LoadCfgPreflightSw = [System.Diagnostics.Stopwatch]::StartNew()
    }
}

function Complete-LoadConfigurationPreflightTiming {
    if ($null -eq $script:LoadCfgPreflightSw) { return }
    $script:LoadCfgPreflightSw.Stop()
    $ms = [int]$script:LoadCfgPreflightSw.Elapsed.TotalMilliseconds
    $sec = [math]::Round($script:LoadCfgPreflightSw.Elapsed.TotalSeconds, 2)
    Write-LogHost ("[TIMING] Суммарно: проверки метаданных и подготовка выгрузки перед запуском конфигуратора: {0} s ({1} ms)" -f $sec, $ms) -ForegroundColor Cyan
}

function Write-LoadConfigurationSessionTotalTiming {
    if ($null -eq $script:LoadCfgTotalSw) { return }
    $ms = [int]$script:LoadCfgTotalSw.Elapsed.TotalMilliseconds
    $sec = [math]::Round($script:LoadCfgTotalSw.Elapsed.TotalSeconds, 2)
    Write-LogHost ("[TIMING] Всего время сессии скрипта (от старта замеров): {0} s ({1} ms)" -f $sec, $ms) -ForegroundColor Cyan
}

function Invoke-DesignerProcessWithTiming {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$ArgumentList,
        [Parameter(Mandatory)][string]$TimingLabel
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    # PS 5.1 Start-Process заново кавычит ArgumentList и режет путь по пробелу.
    $p = Start-ConfigDumpQuotedProcess -FilePath $FilePath -ArgumentList $ArgumentList
    $sw.Stop()
    $ms = [int]$sw.Elapsed.TotalMilliseconds
    $sec = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    Write-LogHost ("[TIMING] {0}: {1} s ({2} ms); код выхода: {3}" -f $TimingLabel, $sec, $ms, $p.ExitCode) -ForegroundColor DarkCyan
    return $p
}

function Write-LogPlatformOutTail {
    param(
        [Parameter(Mandatory = $true)][string] $LiteralPath,
        [int] $TailLines = 40
    )
    if (-not (Test-Path -LiteralPath $LiteralPath)) { return }
    Write-LogHost ("Последние строки лога платформы ({0}):" -f $LiteralPath) -ForegroundColor Yellow
    Get-Content -LiteralPath $LiteralPath -Tail $TailLines -ErrorAction SilentlyContinue | ForEach-Object {
        Write-LogHost ([string]$_)
    }
}

function Remove-ParentConfigurationsSupportFiles {
    param(
        [Parameter(Mandatory = $true)][string] $DumpRootFull,
        [string] $ContextLabel = ''
    )
    $removed = [System.Collections.Generic.List[string]]::new()
    foreach ($leaf in @('Configuration.ParentConfigurations.bin', 'Configuration.ParentConfigurations')) {
        $p = [System.IO.Path]::Combine($DumpRootFull, $leaf)
        if (-not (Test-Path -LiteralPath $p)) { continue }
        Remove-Item -LiteralPath $p -Force -ErrorAction Stop
        $removed.Add($p) | Out-Null
    }
    if ($removed.Count -gt 0) {
        $suffix = if ([string]::IsNullOrWhiteSpace($ContextLabel)) { '' } else { " ($ContextLabel)" }
        foreach ($r in $removed) {
            Write-LogHost ("Удалён файл настроек поддержки{0}: {1}" -f $suffix, $r) -ForegroundColor Yellow
        }
    }
}

function Remove-ConfigDumpInfoFromDumpRoot {
    param(
        [Parameter(Mandatory = $true)][string] $DumpRootFull,
        [string] $ContextLabel = ''
    )
    $p = [System.IO.Path]::Combine($DumpRootFull, 'ConfigDumpInfo.xml')
    if (-not (Test-Path -LiteralPath $p)) { return }
    Remove-Item -LiteralPath $p -Force -ErrorAction Stop
    $suffix = if ([string]::IsNullOrWhiteSpace($ContextLabel)) { '' } else { " ($ContextLabel)" }
    Write-LogHost ("Удалён ConfigDumpInfo.xml{0}: {1}" -f $suffix, $p) -ForegroundColor Yellow
}

function Test-PartialLoadIncludesConfigurationXml {
    param(
        [string[]] $Files = @(),
        [string] $ListFile = ''
    )
    foreach ($f in $Files) {
        if ([string]::IsNullOrWhiteSpace($f)) { continue }
        $t = $f.Trim()
        if ($t -match '(\\|/)Configuration\.xml$') { return $true }
        if ($t -eq 'Configuration.xml') { return $true }
    }
    if (-not [string]::IsNullOrWhiteSpace($ListFile) -and (Test-Path -LiteralPath $ListFile -PathType Leaf)) {
        $enc = New-Object System.Text.UTF8Encoding $false
        foreach ($ln in [System.IO.File]::ReadAllLines($ListFile, $enc)) {
            $t = $ln.Trim()
            if ($t.Length -eq 0 -or $t.StartsWith('#')) { continue }
            if ($t -match '(\\|/)Configuration\.xml$') { return $true }
            if ($t -eq 'Configuration.xml') { return $true }
        }
    }
    return $false
}

function Invoke-NormalizeDumpToLog {
    param(
        [Parameter(Mandatory = $true)][string] $ScriptPath,
        [Parameter(Mandatory = $true)][string] $DumpRoot,
        [switch] $EnsureDependencyStubs,
        [switch] $RepairDocumentRegisterRecordsOnly,
        [switch] $RepairExtensionFormsOnly,
        [switch] $AsConfigurationExtension,
        [string] $ReferenceConfigurationRoot = '',
        [string] $MainConfigurationReferenceRoot = '',
        [string] $TimingLabel = ''
    )
    $swNorm = $null
    if (-not [string]::IsNullOrWhiteSpace($TimingLabel)) {
        $swNorm = [System.Diagnostics.Stopwatch]::StartNew()
    }
    $stream = $null
    
    $splat = @{
        DumpRoot            = $DumpRoot
        MainConfigRootName  = $script:ResolvedMainConfigRootName
        ExtensionRootName   = $script:ResolvedExtensionRootName
    }
    if ($EnsureDependencyStubs) { $splat.EnsureDependencyStubs = $true }
    if ($RepairDocumentRegisterRecordsOnly) { $splat.RepairDocumentRegisterRecordsOnly = $true }
    if ($RepairExtensionFormsOnly) { $splat.RepairExtensionFormsOnly = $true }
    if ($AsConfigurationExtension) { $splat.AsConfigurationExtension = $true }
    if (-not [string]::IsNullOrWhiteSpace($ReferenceConfigurationRoot)) { $splat.ReferenceConfigurationRoot = $ReferenceConfigurationRoot }
    if (-not [string]::IsNullOrWhiteSpace($MainConfigurationReferenceRoot)) { $splat.MainConfigurationReferenceRoot = $MainConfigurationReferenceRoot }
    $pyForChild = $PythonPath
    if ((Get-Variable -Name ResolvedPythonPath -Scope Script -ErrorAction SilentlyContinue) -and $script:ResolvedPythonPath) {
        $pyForChild = $script:ResolvedPythonPath
    }
    try {
        $pyForChild = Resolve-ConfigDumpPythonExe -Preferred $pyForChild
        $script:ResolvedPythonPath = $pyForChild
    }
    catch {
        if ([string]::IsNullOrWhiteSpace($pyForChild)) { throw }
    }
    if (-not [string]::IsNullOrWhiteSpace($pyForChild)) { $splat.PythonPath = $pyForChild }
    if (-not [string]::IsNullOrWhiteSpace($script:ResolvedDumpFormatVersion)) {
        $splat.DumpFormatVersion = $script:ResolvedDumpFormatVersion
    }
    if (-not [string]::IsNullOrWhiteSpace($script:ResolvedCompatibilityMode)) {
        $splat.CompatibilityMode = $script:ResolvedCompatibilityMode
    }

    # Не подмешивать user.settings.json во вложенный Normalize (ConfigName/эталоны из UI).
    $prevNoUserSettings = $env:CONFIGDUMP_NO_USER_SETTINGS
    $env:CONFIGDUMP_NO_USER_SETTINGS = '1'
    try {
        $stream = & $ScriptPath @splat 2>&1
    }
    finally {
        if ($null -eq $prevNoUserSettings) {
            Remove-Item -LiteralPath 'Env:CONFIGDUMP_NO_USER_SETTINGS' -ErrorAction SilentlyContinue
        }
        else {
            $env:CONFIGDUMP_NO_USER_SETTINGS = $prevNoUserSettings
        }
    }

    foreach ($obj in $stream) {
        $s = $obj.ToString()
        Write-LogHost $s
    }
    if ($null -ne $swNorm) {
        $swNorm.Stop()
        $ms = [int]$swNorm.Elapsed.TotalMilliseconds
        $sec = [math]::Round($swNorm.Elapsed.TotalSeconds, 2)
        Write-LogHost ("[TIMING] Normalize-ConfigurationDump ({0}): {1} s ({2} ms)" -f $TimingLabel, $sec, $ms) -ForegroundColor DarkCyan
    }
}

function Resolve-ReferenceConfigurationRootForDump {
    param(
        [string] $UserReferenceRoot,
        [Parameter(Mandatory = $true)][string] $DumpRootFull
    )
    if (-not [string]::IsNullOrWhiteSpace($UserReferenceRoot)) {
        $u = [System.IO.Path]::GetFullPath($UserReferenceRoot)
        if (Test-Path -LiteralPath $u) { return $u }
        return $UserReferenceRoot.Trim()
    }
    $repoRoot = Split-Path -Parent $script:ScriptsRoot
    $leaf = Split-Path -Leaf $DumpRootFull
    $extName = $script:ResolvedExtensionRootName
    $mainName = $script:ResolvedMainConfigRootName
    $isAutoExt = (
        $script:AutoExtensionDirFull -and
        ($DumpRootFull -eq $script:AutoExtensionDirFull)
    )
    # Корни-кандидаты: сначала каталог инструмента (scripts\..), затем RepoRoot из
    # user.settings.json — когда toolkit лежит отдельно от репозитория выгрузки.
    $repoRoots = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($repoRoot)) { [void]$repoRoots.Add($repoRoot) }
    try {
        $settingsRepoRoot = ''
        $settingsPath = Get-ConfigDumpUiSettingsPath
        if (Test-Path -LiteralPath $settingsPath -PathType Leaf) {
            $settings = Read-ConfigDumpSettings
            if ($settings.Contains('RepoRoot') -and -not [string]::IsNullOrWhiteSpace([string]$settings['RepoRoot'])) {
                $settingsRepoRoot = [string]$settings['RepoRoot']
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($settingsRepoRoot)) {
            $sr = [System.IO.Path]::GetFullPath($settingsRepoRoot.Trim())
            if ($repoRoots -notcontains $sr) { [void]$repoRoots.Add($sr) }
        }
    }
    catch {
    }
    if ($isAutoExt) {
        # Эталон расширения в git: сначала фактический leaf (ExtensionSourceDir / MyExt),
        # затем ExtensionRootName — если leaf и имя в настройках разошлись.
        $candidates = New-Object System.Collections.Generic.List[string]
        if (-not [string]::IsNullOrWhiteSpace($leaf)) { [void]$candidates.Add($leaf) }
        if (-not [string]::IsNullOrWhiteSpace($extName) -and $extName -ne $leaf) {
            [void]$candidates.Add($extName)
        }
        foreach ($root in $repoRoots) {
            foreach ($subDir in $candidates) {
                $cand = [System.IO.Path]::Combine($root, $subDir)
                if (Test-Path -LiteralPath $cand) {
                    return [System.IO.Path]::GetFullPath($cand)
                }
            }
        }
        return ''
    }
    elseif (-not [string]::IsNullOrWhiteSpace($extName) -and $leaf -eq $extName) {
        $subDir = $extName
    }
    else {
        $subDir = $mainName
    }
    if ([string]::IsNullOrWhiteSpace($subDir)) { return '' }
    foreach ($root in $repoRoots) {
        $cand = [System.IO.Path]::Combine($root, $subDir)
        if (Test-Path -LiteralPath $cand) {
            return [System.IO.Path]::GetFullPath($cand)
        }
    }
    return ''
}

function Resolve-MainConfigurationReferenceRootForDump {
    param(
        [string] $UserMainRoot,
        [Parameter(Mandatory = $true)][string] $DumpRootFull
    )
    if (-not [string]::IsNullOrWhiteSpace($UserMainRoot)) {
        $u = [System.IO.Path]::GetFullPath($UserMainRoot.Trim())
        if (Test-Path -LiteralPath $u) { return $u }
        return ''
    }
    $extName = $script:ResolvedExtensionRootName
    $mainName = $script:ResolvedMainConfigRootName
    $isAutoExt = (
        $script:AutoExtensionDirFull -and
        ($DumpRootFull -eq $script:AutoExtensionDirFull)
    )
    $leaf = Split-Path -Leaf $DumpRootFull
    $isExtByName = (-not [string]::IsNullOrWhiteSpace($extName) -and $leaf -eq $extName)
    if (-not $isAutoExt -and -not $isExtByName) { return '' }
    if ([string]::IsNullOrWhiteSpace($mainName)) { return '' }
    $parent = Split-Path -Parent $DumpRootFull
    $sibling = [System.IO.Path]::Combine($parent, $mainName)
    if (Test-Path -LiteralPath $sibling) {
        return [System.IO.Path]::GetFullPath($sibling)
    }
    return ''
}

trap {
    if (
        (Get-Variable -Name SessionLogFile -Scope Script -ErrorAction SilentlyContinue) -and
        -not [string]::IsNullOrWhiteSpace($script:SessionLogFile)
    ) {
        try {
            Write-SessionLogLine ('FATAL: {0}' -f $_)
        }
        catch {
            # журнал недоступен
        }
    }
    throw
}

function Invoke-PythonMetadataChecks {
    param(
        [Parameter(Mandatory = $true)][string[]] $Arguments,
        [switch] $CaptureOutput,
        [string] $TimingLabel = ''
    )
    $tool = Join-Path -Path $script:ScriptsRoot -ChildPath "metadata_checks.py"
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) {
        throw "Не найден Python-скрипт проверок: $tool"
    }
    if (-not (Get-Variable -Name ResolvedPythonPath -Scope Script -ErrorAction SilentlyContinue)) {
        $script:ResolvedPythonPath = $null
    }
    if (-not $script:ResolvedPythonPath) {
        $preferred = $PythonPath
        try {
            $script:ResolvedPythonPath = Resolve-ConfigDumpPythonExe -Preferred $preferred
        }
        catch {
            throw
        }
    }
    if (-not $script:ResolvedPythonPath) {
        throw "Не найден рабочий интерпретатор Python. Укажите корректный -PythonPath (полный путь к интерпретатору)."
    }

    # Windows PowerShell 5.1 декодирует stdout/stderr внешних процессов в OEM (CP866), а Python пишет UTF-8 → «кракозябры».
    # Пишем вывод в файлы и читаем как UTF-8; PYTHONIOENCODING фиксирует кодировку потоков у дочернего процесса.
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $savedPyIoEnc = $env:PYTHONIOENCODING
    $tmpOut = $null
    $tmpErr = $null
    try {
        $env:PYTHONIOENCODING = 'utf-8'
        $tmpOut = Join-Path $env:TEMP ("pymdchk-{0}-out.txt" -f ([Guid]::NewGuid().ToString('N')))
        $tmpErr = Join-Path $env:TEMP ("pymdchk-{0}-err.txt" -f ([Guid]::NewGuid().ToString('N')))
        $swPy = $null
        if (-not [string]::IsNullOrWhiteSpace($TimingLabel)) {
            $swPy = [System.Diagnostics.Stopwatch]::StartNew()
        }
        # PS 5.1 Start-Process режет путь с пробелом (Program Files, каталог выгрузки) — код 2 без текста.
        $pyArgList = @($tool) + @($Arguments)
        $proc = Start-ConfigDumpQuotedProcess -FilePath $script:ResolvedPythonPath -ArgumentList $pyArgList -RedirectStandardOutput $tmpOut -RedirectStandardError $tmpErr -NoNewWindow
        $code = $proc.ExitCode

        $utf8 = [System.Text.Encoding]::UTF8
        $stdoutText = if (Test-Path -LiteralPath $tmpOut) { [System.IO.File]::ReadAllText($tmpOut, $utf8) } else { '' }
        $stderrText = if (Test-Path -LiteralPath $tmpErr) { [System.IO.File]::ReadAllText($tmpErr, $utf8) } else { '' }

        $lineList = [System.Collections.Generic.List[string]]::new()
        foreach ($block in @($stderrText, $stdoutText)) {
            if ([string]::IsNullOrWhiteSpace($block)) { continue }
            $t = $block.TrimEnd("`r", "`n")
            if ($t.Length -eq 0) { continue }
            foreach ($ln in ($t -split "`r?`n")) {
                $null = $lineList.Add($ln)
            }
        }
        $out = @($lineList)
        if ($null -ne $swPy) {
            $swPy.Stop()
            $ms = [int]$swPy.Elapsed.TotalMilliseconds
            $sec = [math]::Round($swPy.Elapsed.TotalSeconds, 2)
            Write-LogHost ("[TIMING] Python metadata_checks ({0}): {1} s ({2} ms); код: {3}" -f $TimingLabel, $sec, $ms, $code) -ForegroundColor DarkCyan
        }
    }
    finally {
        if ([string]::IsNullOrEmpty($savedPyIoEnc)) {
            Remove-Item Env:\PYTHONIOENCODING -ErrorAction SilentlyContinue
        }
        else {
            $env:PYTHONIOENCODING = $savedPyIoEnc
        }
        $ErrorActionPreference = $prevEap
        if ($tmpOut) { Remove-Item -LiteralPath $tmpOut -Force -ErrorAction SilentlyContinue }
        if ($tmpErr) { Remove-Item -LiteralPath $tmpErr -Force -ErrorAction SilentlyContinue }
    }
    if ($code -ne 0) {
        $details = if ($out -and $out.Count -gt 0) { "`n$([string]::Join("`n", $out))" } else { "" }
        Write-SessionLogLine ("Скрипт проверок (Python {0}), код выхода: {1}{2}" -f $script:ResolvedPythonPath, $code, $details)

        $joinedOut = if ($out -and $out.Count -gt 0) { [string]::Join([Environment]::NewLine, $out) } else { '' }
        $isDepCheck = ($Arguments -contains 'check-dependencies')
        $depCheckFailed = ($code -eq 1) -and $isDepCheck -and ($joinedOut -match 'Проверка метаданных')

        if ($depCheckFailed) {
            $hint = @"

Это не сбой интерпретатора Python: в XML выгрузки есть ссылки (cfg:* / xr:Ref / QueryText), для которых нет соответствующего объекта в Configuration.xml (ChildObjects).

Частые причины: на диске неполная выгрузка (инкремент без полного дерева) или урезанный фрагмент конфигурации.

Что сделать: выложить полный каталог выгрузки (Sync -Mode FullTree), либо -EnsureDependenciesIfMissing, либо при загрузке в ИБ с уже полной метаданной базой — -SkipDependencyChecks.
"@
            $depMsg = "Проверка зависимостей выгрузки не пройдена (код $code).$details$hint"
            Write-LogHost $depMsg -ForegroundColor Red
            throw $depMsg
        }

        if (($code -eq 2) -or ($joinedOut -match 'Каталог не найден')) {
            $metaMsg = "Ошибка проверки метаданных (код ${code}).$details"
            Write-LogHost $metaMsg -ForegroundColor Red
            throw $metaMsg
        }

        Write-LogHost ("Скрипт metadata_checks.py завершился с кодом {0}.{1}" -f $code, $details) -ForegroundColor Red
        throw "Скрипт metadata_checks.py завершился с кодом ${code}.$details"
    }
    if ($CaptureOutput) {
        return [pscustomobject]@{
            ExitCode = $code
            Output   = @($out)
        }
    }
    return [pscustomobject]@{
        ExitCode = $code
        Output   = @()
    }
}

function Invoke-PullDynamicListMainTablesFromReference {
    param(
        [Parameter(Mandatory = $true)][string] $DumpRootFull,
        [Parameter(Mandatory = $true)][string] $ReferenceRootFull,
        [string] $MainReferenceRootFull = '',
        [string] $MainDumpRootFull = '',
        [string] $TimingLabel = ''
    )
    if ([string]::IsNullOrWhiteSpace($DumpRootFull) -or [string]::IsNullOrWhiteSpace($ReferenceRootFull)) {
        return
    }
    if (-not (Test-Path -LiteralPath $ReferenceRootFull -PathType Container)) {
        Write-LogWarning "Добор DynamicList MainTable: эталон не найден: $ReferenceRootFull"
        return
    }
    $pullArgs = @(
        'pull-dynamic-list-main-tables'
        '--dump-root', $DumpRootFull
        '--reference-root', $ReferenceRootFull
    )
    if (-not [string]::IsNullOrWhiteSpace($MainReferenceRootFull) -and (Test-Path -LiteralPath $MainReferenceRootFull -PathType Container)) {
        $pullArgs += @('--main-reference-root', $MainReferenceRootFull)
    }
    if (-not [string]::IsNullOrWhiteSpace($MainDumpRootFull) -and (Test-Path -LiteralPath $MainDumpRootFull -PathType Container)) {
        $pullArgs += @('--main-dump-root', $MainDumpRootFull)
    }
    $pullRes = Invoke-PythonMetadataChecks -Arguments $pullArgs -CaptureOutput -TimingLabel $TimingLabel
    if ($pullRes.ExitCode -ne 0) {
        throw "Добор DynamicList MainTable из эталона не выполнен (код $($pullRes.ExitCode))."
    }
    foreach ($ln in @($pullRes.Output)) {
        if ([string]::IsNullOrWhiteSpace($ln)) { continue }
        Write-LogHost $ln -ForegroundColor DarkCyan
    }
}

# Префикс в cfg:DocumentRef.Имя -> тег в ChildObjects Configuration.xml
$script:CfPrefixToChildTag = @{
    'DocumentRef'                   = 'Document'
    'CatalogRef'                    = 'Catalog'
    'EnumRef'                       = 'Enum'
    'ChartOfCharacteristicTypesRef' = 'ChartOfCharacteristicTypes'
    'ChartOfAccountsRef'            = 'ChartOfAccounts'
    'ChartOfCalculationTypesRef'    = 'ChartOfCalculationTypes'
    'ExchangePlanRef'               = 'ExchangePlan'
    'BusinessProcessRef'            = 'BusinessProcess'
    'TaskRef'                       = 'Task'
    'DocumentJournalRef'            = 'DocumentJournal'
    'DataProcessorObject'           = 'DataProcessor'
    'ReportObject'                  = 'Report'
    'CatalogObject'                 = 'Catalog'
    'DocumentObject'                = 'Document'
}

$script:QueryRefPrefixToChildTag = @{
    'Документ'             = 'Document'
    'Document'             = 'Document'
    'Справочник'           = 'Catalog'
    'Catalog'              = 'Catalog'
    'Перечисление'         = 'Enum'
    'Enum'                 = 'Enum'
    'ПланВидовХарактеристик' = 'ChartOfCharacteristicTypes'
    'ChartOfCharacteristicTypes' = 'ChartOfCharacteristicTypes'
    'ПланСчетов'           = 'ChartOfAccounts'
    'ChartOfAccounts'      = 'ChartOfAccounts'
    'ПланВидовРасчета'     = 'ChartOfCalculationTypes'
    'ChartOfCalculationTypes' = 'ChartOfCalculationTypes'
    'ПланОбмена'           = 'ExchangePlan'
    'ExchangePlan'         = 'ExchangePlan'
    'БизнесПроцесс'        = 'BusinessProcess'
    'BusinessProcess'      = 'BusinessProcess'
    'Задача'               = 'Task'
    'Task'                 = 'Task'
    'ЖурналДокументов'     = 'DocumentJournal'
    'DocumentJournal'      = 'DocumentJournal'
    'РегистрСведений'      = 'InformationRegister'
    'InformationRegister'  = 'InformationRegister'
    'РегистрНакопления'    = 'AccumulationRegister'
    'AccumulationRegister' = 'AccumulationRegister'
    'РегистрБухгалтерии'   = 'AccountingRegister'
    'AccountingRegister'   = 'AccountingRegister'
    'РегистрРасчета'       = 'CalculationRegister'
    'CalculationRegister'  = 'CalculationRegister'
}

function Get-ConfigurationChildObjectKeys {
    param([string] $DumpRootFull)
    $cfgPath = [System.IO.Path]::Combine($DumpRootFull, 'Configuration.xml')
    $keys = @{}
    if (-not (Test-Path -LiteralPath $cfgPath)) {
        return $keys
    }
    try {
        $xml = New-Object System.Xml.XmlDocument
        $xml.PreserveWhitespace = $true
        $xml.Load($cfgPath)
    }
    catch {
        Write-LogWarning "Не удалось прочитать Configuration.xml для проверки ссылок: $($_.Exception.Message)"
        return $keys
    }
    $root = $xml.DocumentElement
    if ($null -eq $root -or $root.LocalName -ne 'MetaDataObject') { return $keys }
    $conf = $null
    foreach ($n in $root.ChildNodes) {
        if ($n.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        if ($n.LocalName -eq 'Configuration') { $conf = $n; break }
    }
    if ($null -eq $conf) { return $keys }
    $co = $null
    foreach ($n in $conf.ChildNodes) {
        if ($n.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        if ($n.LocalName -eq 'ChildObjects') { $co = $n; break }
    }
    if ($null -eq $co) { return $keys }
    foreach ($n in $co.ChildNodes) {
        if ($n.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        $nm = $n.InnerText.Trim()
        if (-not [string]::IsNullOrWhiteSpace($nm)) {
            $keys["$($n.LocalName).$nm"] = $true
        }
    }
    return $keys
}

function Get-ConfigurationNameFromDump {
    param([Parameter(Mandatory = $true)][string] $DumpRootFull)
    $cfgPath = [System.IO.Path]::Combine($DumpRootFull, 'Configuration.xml')
    if (-not (Test-Path -LiteralPath $cfgPath)) {
        return $null
    }
    try {
        $xml = New-Object System.Xml.XmlDocument
        $xml.PreserveWhitespace = $true
        $xml.Load($cfgPath)
    }
    catch {
        Write-LogWarning "Не удалось прочитать Configuration.xml для имени конфигурации/расширения: $($_.Exception.Message)"
        return $null
    }
    $root = $xml.DocumentElement
    if ($null -eq $root -or $root.LocalName -ne 'MetaDataObject') { return $null }
    foreach ($n in $root.ChildNodes) {
        if ($n.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        if ($n.LocalName -ne 'Configuration') { continue }
        foreach ($p in $n.ChildNodes) {
            if ($p.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
            if ($p.LocalName -ne 'Properties') { continue }
            foreach ($c in $p.ChildNodes) {
                if ($c.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
                if ($c.LocalName -eq 'Name') {
                    $nm = $c.InnerText.Trim()
                    if (-not [string]::IsNullOrWhiteSpace($nm)) { return $nm }
                }
            }
        }
        break
    }
    return $null
}

function Test-FragmentCfgReferences {
    param(
        [string] $DumpRootFull,
        [hashtable] $ChildKeys
    )
    if ($ChildKeys.Count -eq 0) {
        Write-LogWarning "Проверка ссылок: нет объектов в Configuration.xml (ChildObjects пуст или файл отсутствует)."
        return
    }
    $rx = [regex]'cfg:(\w+)\.(\w+)'
    $rxRef = [regex]'<xr:Ref>\s*([^<]+?)\s*</xr:Ref>'
    $qPrefixes = @($script:QueryRefPrefixToChildTag.Keys | ForEach-Object { [regex]::Escape($_) }) -join '|'
    $rxQuery = if ([string]::IsNullOrWhiteSpace($qPrefixes)) { $null } else { [regex]("(?<![\w])($qPrefixes)\.([\wА-Яа-я]+)") }
    $missing = [System.Collections.Generic.HashSet[string]]::new()
    $allXml = Get-ChildItem -LiteralPath $DumpRootFull -Recurse -Filter '*.xml' -File -ErrorAction Stop
    foreach ($f in $allXml) {
        if ($f.Name -eq 'Configuration.xml' -and $f.DirectoryName -eq $DumpRootFull) { continue }
        $text = [System.IO.File]::ReadAllText($f.FullName)
        foreach ($m in $rx.Matches($text)) {
            $prefix = $m.Groups[1].Value
            $objName = $m.Groups[2].Value
            if (-not $script:CfPrefixToChildTag.ContainsKey($prefix)) { continue }
            $tag = $script:CfPrefixToChildTag[$prefix]
            $key = "$tag.$objName"
            if (-not $ChildKeys.ContainsKey($key)) {
                $null = $missing.Add("$($f.FullName) -> $key ($prefix)")
            }
        }
        foreach ($m in $rxRef.Matches($text)) {
            $v = $m.Groups[1].Value.Trim()
            $idx = $v.IndexOf('.')
            if ($idx -lt 1) { continue }
            $tag = $v.Substring(0, $idx)
            if ($tag -eq 'StdPicture') { continue }
            $objName = $v.Substring($idx + 1)
            if ([string]::IsNullOrWhiteSpace($objName)) { continue }
            $key = "$tag.$objName"
            if (-not $ChildKeys.ContainsKey($key)) {
                $null = $missing.Add("$($f.FullName) -> $key (xr:Ref)")
            }
        }
        if ($rxQuery) {
            foreach ($m in $rxQuery.Matches($text)) {
                $prefix = $m.Groups[1].Value
                $objName = $m.Groups[2].Value
                $tag = $script:QueryRefPrefixToChildTag[$prefix]
                $key = "$tag.$objName"
                if (-not $ChildKeys.ContainsKey($key)) {
                    $null = $missing.Add("$($f.FullName) -> $key (QueryText)")
                }
            }
        }
    }
    if ($missing.Count -gt 0) {
        $msg = @"
Проверка метаданных: в XML есть ссылки на объекты метаданных (cfg:* и xr:Ref), для которых нет объекта в Configuration.xml.

Частая причина ошибки XDTO (свойство Type) при загрузке Form.xml — реквизиты формы ссылаются на
документы/справочники, не входящие во фрагмент выгрузки.

Отсутствующие соответствия (фрагмент списка):
$([string]::Join("`r`n", ($missing | Sort-Object)))

Что сделать:
- Добавить в выгрузку перечисленные объекты метаданных (и при необходимости их зависимости), или
- Выполнять частичную загрузку (-Files / -ListFile) в ИБ с уже загруженной полной конфигурацией.
"@
        throw $msg
    }
    Write-LogHost "Проверка ссылок на метаданные (cfg:* / xr:Ref): конфликтов с Configuration.xml не найдено." -ForegroundColor Green
}

function Get-MissingCfgReferences {
    param(
        [string] $DumpRootFull,
        [hashtable] $ChildKeys
    )
    $missing = [System.Collections.Generic.HashSet[string]]::new()
    if ($ChildKeys.Count -eq 0) { return $missing }

    $rx = [regex]'cfg:(\w+)\.(\w+)'
    $rxRef = [regex]'<xr:Ref>\s*([^<]+?)\s*</xr:Ref>'
    $qPrefixes = @($script:QueryRefPrefixToChildTag.Keys | ForEach-Object { [regex]::Escape($_) }) -join '|'
    $rxQuery = if ([string]::IsNullOrWhiteSpace($qPrefixes)) { $null } else { [regex]("(?<![\w])($qPrefixes)\.([\wА-Яа-я]+)") }
    $allXml = Get-ChildItem -LiteralPath $DumpRootFull -Recurse -Filter '*.xml' -File -ErrorAction Stop
    foreach ($f in $allXml) {
        if ($f.Name -eq 'Configuration.xml' -and $f.DirectoryName -eq $DumpRootFull) { continue }
        $text = [System.IO.File]::ReadAllText($f.FullName)
        foreach ($m in $rx.Matches($text)) {
            $prefix = $m.Groups[1].Value
            $objName = $m.Groups[2].Value
            if (-not $script:CfPrefixToChildTag.ContainsKey($prefix)) { continue }
            $tag = $script:CfPrefixToChildTag[$prefix]
            $key = "$tag.$objName"
            if (-not $ChildKeys.ContainsKey($key)) {
                $null = $missing.Add($key)
            }
        }
        foreach ($m in $rxRef.Matches($text)) {
            $v = $m.Groups[1].Value.Trim()
            $idx = $v.IndexOf('.')
            if ($idx -lt 1) { continue }
            $tag = $v.Substring(0, $idx)
            if ($tag -eq 'StdPicture') { continue }
            $objName = $v.Substring($idx + 1)
            if ([string]::IsNullOrWhiteSpace($objName)) { continue }
            $key = "$tag.$objName"
            if (-not $ChildKeys.ContainsKey($key)) {
                $null = $missing.Add($key)
            }
        }
        if ($rxQuery) {
            foreach ($m in $rxQuery.Matches($text)) {
                $prefix = $m.Groups[1].Value
                $objName = $m.Groups[2].Value
                $tag = $script:QueryRefPrefixToChildTag[$prefix]
                $key = "$tag.$objName"
                if (-not $ChildKeys.ContainsKey($key)) {
                    $null = $missing.Add($key)
                }
            }
        }
    }
    return $missing
}

function Test-ChildObjectFilesConsistency {
    param([string] $DumpRootFull)

    # Проверяем объекты, у которых в выгрузке есть подкаталог Forms.
    $foldersToCheck = @('DataProcessors', 'Reports', 'Catalogs', 'Documents')
    foreach ($folderName in $foldersToCheck) {
        $folderPath = [System.IO.Path]::Combine($DumpRootFull, $folderName)
        if (-not (Test-Path -LiteralPath $folderPath -PathType Container)) { continue }

        $objectXmlFiles = Get-ChildItem -LiteralPath $folderPath -Filter '*.xml' -File -ErrorAction SilentlyContinue
        foreach ($xmlFile in $objectXmlFiles) {
            $objName = [System.IO.Path]::GetFileNameWithoutExtension($xmlFile.Name)
            $objDir = [System.IO.Path]::Combine($folderPath, $objName)
            $formsDir = [System.IO.Path]::Combine($objDir, 'Forms')
            if (-not (Test-Path -LiteralPath $formsDir -PathType Container)) { continue }

            $formsInFiles = [System.Collections.Generic.HashSet[string]]::new()
            $formFiles = Get-ChildItem -LiteralPath $formsDir -Filter '*.xml' -File -ErrorAction SilentlyContinue
            foreach ($ff in $formFiles) {
                $null = $formsInFiles.Add([System.IO.Path]::GetFileNameWithoutExtension($ff.Name))
            }

            $formsInChild = [System.Collections.Generic.HashSet[string]]::new()
            try {
                $xml = New-Object System.Xml.XmlDocument
                $xml.PreserveWhitespace = $true
                $xml.Load($xmlFile.FullName)
                $root = $xml.DocumentElement
                if ($null -ne $root -and $root.LocalName -eq 'MetaDataObject') {
                    $typeNode = $null
                    foreach ($n in $root.ChildNodes) {
                        if ($n.NodeType -eq [System.Xml.XmlNodeType]::Element) { $typeNode = $n; break }
                    }
                    if ($null -ne $typeNode) {
                        foreach ($cn in $typeNode.ChildNodes) {
                            if ($cn.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
                            if ($cn.LocalName -ne 'ChildObjects') { continue }
                            foreach ($co in $cn.ChildNodes) {
                                if ($co.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
                                if ($co.LocalName -ne 'Form') { continue }
                                $nm = $co.InnerText.Trim()
                                if (-not [string]::IsNullOrWhiteSpace($nm)) {
                                    $null = $formsInChild.Add($nm)
                                }
                            }
                        }
                    }
                }
            }
            catch {
                Write-LogWarning "Не удалось проверить ChildObjects в $($xmlFile.FullName): $($_.Exception.Message)"
                continue
            }

            foreach ($nm in $formsInFiles) {
                if (-not $formsInChild.Contains($nm)) {
                    Write-LogWarning "Файл формы есть, но не указан в ChildObjects: $folderName.$objName -> Form.$nm"
                }
            }
            foreach ($nm in $formsInChild) {
                if (-not $formsInFiles.Contains($nm)) {
                    Write-LogWarning "Форма указана в ChildObjects, но файл отсутствует: $folderName.$objName -> Form.$nm"
                }
            }
        }
    }
}

if (-not (Test-Path -LiteralPath $PathTo1C)) {
    throw "Не найден исполняемый файл платформы: $PathTo1C"
}

$hasF = -not [string]::IsNullOrWhiteSpace($InfobasePath)
$hasS = -not [string]::IsNullOrWhiteSpace($ServerConnection)
if (-not $hasF -and -not $hasS) {
    throw "Укажите -InfobasePath (/F) и/или -ServerConnection (/S)."
}

$hasDir = -not [string]::IsNullOrWhiteSpace($SourceDir)
$hasArc = -not [string]::IsNullOrWhiteSpace($ArchivePath)
if ($hasDir -and $hasArc) {
    throw "Укажите только один источник: -SourceDir или -ArchivePath."
}
if (-not $hasDir -and -not $hasArc) {
    throw "Укажите -SourceDir (каталог выгрузки) или -ArchivePath (ZIP)."
}

if ($hasDir -and -not (Test-Path -LiteralPath $SourceDir -PathType Container)) {
    throw "Не найден каталог выгрузки: $SourceDir"
}
if ($hasArc -and -not (Test-Path -LiteralPath $ArchivePath -PathType Leaf)) {
    throw "Не найден архив: $ArchivePath"
}

$partial = ($Files.Count -gt 0) -or (-not [string]::IsNullOrWhiteSpace($ListFile))
if ($partial -and $hasArc) {
    throw "Частичная загрузка (-Files / -ListFile) с -ArchivePath в одном запуске не поддерживается скриптом; используйте каталог -SourceDir."
}

if ($EnsureDependencyStubs -and -not $hasDir) {
    throw "-EnsureDependencyStubs используется только с -SourceDir."
}
if ($EnsureDependenciesIfMissing -and -not $hasDir) {
    throw "-EnsureDependenciesIfMissing используется только с -SourceDir."
}
if ($EnsureDependenciesIfMissing -and $partial) {
    throw "-EnsureDependenciesIfMissing не применяется при частичной загрузке (-Files / -ListFile)."
}
if ($NoAutoDependencyStubs -and $SkipDependencyChecks) {
    Write-LogWarning "-NoAutoDependencyStubs не имеет эффекта вместе с -SkipDependencyChecks."
}

if ([string]::IsNullOrWhiteSpace($MainConfigRootName)) {
    $MainConfigRootName = Get-ConfigDumpDefaultMainConfigRootName
}
$script:ResolvedMainConfigRootName = $MainConfigRootName.Trim()
# Не передан → дефолт имени папки расширения; явная пустая строка → не искать соседнюю папку.
if (-not $PSBoundParameters.ContainsKey('ExtensionRootName')) {
    $script:ResolvedExtensionRootName = Get-ConfigDumpDefaultExtensionRootName
}
else {
    $script:ResolvedExtensionRootName = if ($null -eq $ExtensionRootName) { '' } else { $ExtensionRootName.Trim() }
}

# ConvertDumpFormat — экспериментальная функция, по умолчанию выключена.
# Выгрузка остаётся со своими штампами. -SkipFormatRepair отменяет ключ целиком.
$script:FormatConversionRequested = [bool]$ConvertDumpFormat -and -not $SkipFormatRepair
if ($script:FormatConversionRequested) {
    $script:ResolvedDumpFormatVersion = Resolve-ConfigDumpFormatVersionFrom1CPath -PathTo1C $PathTo1C
    if ([string]::IsNullOrWhiteSpace($script:ResolvedDumpFormatVersion)) {
        $script:ResolvedDumpFormatVersion = Get-ConfigDumpDefaultDumpFormatVersion
    }
    $script:ResolvedCompatibilityMode = Resolve-ConfigDumpCompatibilityModeFrom1CPath -PathTo1C $PathTo1C
    if ([string]::IsNullOrWhiteSpace($script:ResolvedCompatibilityMode)) {
        $script:ResolvedCompatibilityMode = Get-ConfigDumpCompatibilityModeForFormatVersion -DumpFormatVersion $script:ResolvedDumpFormatVersion
    }
    Write-LogHost ("Экспериментальная конвертация формата включена: цель {0} (CompatibilityMode={1})" -f $script:ResolvedDumpFormatVersion, $script:ResolvedCompatibilityMode) -ForegroundColor DarkCyan
}
else {
    $script:ResolvedDumpFormatVersion = ''
    $script:ResolvedCompatibilityMode = ''
    if ($SkipFormatRepair -and $ConvertDumpFormat) {
        Write-LogHost 'Экспериментальная конвертация формата не выполняется (-SkipFormatRepair).' -ForegroundColor DarkGray
    }
    else {
        Write-LogHost 'Экспериментальная конвертация формата выключена: выгрузка остаётся в своём формате.' -ForegroundColor DarkGray
    }
}

$SourceDirFull = $null
$autoExtensionDirFull = $null
$script:AutoExtensionDirFull = $null
if ($hasDir) {
    $SourceDirFull = [System.IO.Path]::GetFullPath((Resolve-Path -LiteralPath $SourceDir).Path)
    if (-not $partial -and -not $AllExtensions -and -not $NoAutoExtension) {
        if (-not [string]::IsNullOrWhiteSpace($ExtensionSourceDir)) {
            if (-not (Test-Path -LiteralPath $ExtensionSourceDir -PathType Container)) {
                throw "Не найден каталог расширения (-ExtensionSourceDir): $ExtensionSourceDir"
            }
            $candidateFull = [System.IO.Path]::GetFullPath((Resolve-Path -LiteralPath $ExtensionSourceDir).Path)
            if ($candidateFull -eq $SourceDirFull) {
                throw '-ExtensionSourceDir совпадает с -SourceDir.'
            }
            $anyItem = @(Get-ChildItem -LiteralPath $candidateFull -Force -ErrorAction SilentlyContinue)
            if ($anyItem.Count -gt 0) {
                $autoExtensionDirFull = $candidateFull
            }
            else {
                Write-LogWarning ("Каталог расширения пуст — автозагрузка пропущена: {0}" -f $candidateFull)
            }
        }
        elseif (-not [string]::IsNullOrWhiteSpace($script:ResolvedExtensionRootName)) {
            $parentOfSource = Split-Path -Parent $SourceDirFull
            if (-not [string]::IsNullOrWhiteSpace($parentOfSource)) {
                $candidateExt = [System.IO.Path]::Combine($parentOfSource, $script:ResolvedExtensionRootName)
                if ((Test-Path -LiteralPath $candidateExt -PathType Container)) {
                    $candidateFull = [System.IO.Path]::GetFullPath($candidateExt)
                    if ($candidateFull -ne $SourceDirFull) {
                        $anyItem = @(Get-ChildItem -LiteralPath $candidateExt -Force -ErrorAction SilentlyContinue)
                        if ($anyItem.Count -gt 0) {
                            $autoExtensionDirFull = $candidateFull
                        }
                    }
                }
            }
        }
    }
    $script:AutoExtensionDirFull = $autoExtensionDirFull
}

$resolvedRefRootMain = ''
$resolvedRefRootExt = ''
if ($null -ne $SourceDirFull) {
    $resolvedRefRootMain = Resolve-ReferenceConfigurationRootForDump -UserReferenceRoot $ReferenceConfigurationRoot -DumpRootFull $SourceDirFull
}
if ($null -ne $autoExtensionDirFull) {
    $resolvedRefRootExt = Resolve-ReferenceConfigurationRootForDump -UserReferenceRoot $ReferenceConfigurationRoot -DumpRootFull $autoExtensionDirFull
}

$resolvedMainCfgForExt = ''
if ($null -ne $autoExtensionDirFull) {
    $resolvedMainCfgForExt = Resolve-MainConfigurationReferenceRootForDump -UserMainRoot $MainConfigurationReferenceRoot -DumpRootFull $autoExtensionDirFull
    # Явный -ExtensionSourceDir (или сосед с другим leaf, чем ExtensionRootName): основная КФ — это -SourceDir.
    if ([string]::IsNullOrWhiteSpace($resolvedMainCfgForExt) -and -not [string]::IsNullOrWhiteSpace($SourceDirFull)) {
        $resolvedMainCfgForExt = $SourceDirFull
    }
}

if ($hasDir -and -not $partial) {
    $requireCfgMain = [System.IO.Path]::Combine($SourceDirFull, 'Configuration.xml')
    if (-not (Test-Path -LiteralPath $requireCfgMain -PathType Leaf)) {
        $norm = Join-Path -Path $script:ScriptsRoot -ChildPath "Normalize-ConfigurationDump.ps1"
        Write-LogHost "В каталоге выгрузки отсутствует Configuration.xml. Запуск автоматической генерации: $norm" -ForegroundColor Yellow
        Invoke-NormalizeDumpToLog -ScriptPath $norm -DumpRoot $SourceDirFull -TimingLabel 'автогенерация Configuration.xml: основная выгрузка'
    }
    if ($null -ne $autoExtensionDirFull) {
        $requireCfgExt = [System.IO.Path]::Combine($autoExtensionDirFull, 'Configuration.xml')
        if (-not (Test-Path -LiteralPath $requireCfgExt -PathType Leaf)) {
            $norm = Join-Path -Path $script:ScriptsRoot -ChildPath "Normalize-ConfigurationDump.ps1"
            Write-LogHost "В каталоге расширения отсутствует Configuration.xml. Запуск автоматической генерации: $norm" -ForegroundColor Yellow
            Invoke-NormalizeDumpToLog -ScriptPath $norm -DumpRoot $autoExtensionDirFull -AsConfigurationExtension -TimingLabel 'автогенерация Configuration.xml: расширение'
        }
    }
}

if ($hasDir) {
    Write-LogHost "Проверка файлов объектов (до заглушек и загрузки)…" -ForegroundColor Cyan
    $preMain = Invoke-PythonMetadataChecks -Arguments @('check-object-files', '--dump-root', $SourceDirFull) -CaptureOutput -TimingLabel 'check-object-files: основная выгрузка'
    foreach ($line in @($preMain.Output)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        Write-LogHost $line -ForegroundColor Green
    }
    if ($null -ne $autoExtensionDirFull) {
        $preExt = Invoke-PythonMetadataChecks -Arguments @('check-object-files', '--dump-root', $autoExtensionDirFull) -CaptureOutput -TimingLabel 'check-object-files: расширение'
        foreach ($line in @($preExt.Output)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            Write-LogHost $line -ForegroundColor Green
        }
    }
}

Start-LoadConfigurationTotalTiming
Start-LoadConfigurationPreflightTiming
Write-LogHost '[TIMING] Замеры: каждый шаг ниже с префиксом [TIMING]; суммарно «проверки и подготовка» — перед первым /LoadConfigFromFiles.' -ForegroundColor DarkGray

if ($NormalizeFirst -or ($EnsureDependencyStubs -and ($SkipDependencyChecks -or $NoAutoDependencyStubs))) {
    if (-not $hasDir) {
        throw "-NormalizeFirst имеет смысл только с -SourceDir."
    }
    $norm = Join-Path -Path $script:ScriptsRoot -ChildPath "Normalize-ConfigurationDump.ps1"
    if (-not (Test-Path -LiteralPath $norm)) {
        throw "Не найден скрипт нормализации: $norm"
    }
    Write-LogHost "Нормализация выгрузки: $norm" -ForegroundColor Cyan
    if ($EnsureDependencyStubs) {
        Invoke-NormalizeDumpToLog -ScriptPath $norm -DumpRoot $SourceDir -EnsureDependencyStubs -ReferenceConfigurationRoot $resolvedRefRootMain -TimingLabel 'ранняя нормализация: основная выгрузка с заглушками'
    }
    else {
        Invoke-NormalizeDumpToLog -ScriptPath $norm -DumpRoot $SourceDir -TimingLabel 'ранняя нормализация: основная выгрузка'
    }
    if ($null -ne $autoExtensionDirFull) {
        Write-LogHost ("Нормализация выгрузки расширения ({0}): {1}" -f (Split-Path -Leaf $autoExtensionDirFull), $norm) -ForegroundColor Cyan
        if ($EnsureDependencyStubs) {
            Invoke-NormalizeDumpToLog -ScriptPath $norm -DumpRoot $autoExtensionDirFull -AsConfigurationExtension -EnsureDependencyStubs -ReferenceConfigurationRoot $resolvedRefRootExt -MainConfigurationReferenceRoot $resolvedMainCfgForExt -TimingLabel 'ранняя нормализация: расширение с заглушками'
        }
        else {
            Invoke-NormalizeDumpToLog -ScriptPath $norm -DumpRoot $autoExtensionDirFull -AsConfigurationExtension -TimingLabel 'ранняя нормализация: расширение'
        }
    }
}

if ($hasDir -and -not $partial -and -not $SkipDependencyChecks -and -not $NoAutoDependencyStubs) {
    if (-not [string]::IsNullOrWhiteSpace($resolvedRefRootMain)) {
        Invoke-PullDynamicListMainTablesFromReference -DumpRootFull $SourceDirFull -ReferenceRootFull $resolvedRefRootMain -TimingLabel 'pull-dynamic-list MainTable: основная КФ'
    }
    if ($null -ne $autoExtensionDirFull -and -not [string]::IsNullOrWhiteSpace($resolvedRefRootExt)) {
        $mainRefForExtPull = $resolvedRefRootMain
        if ([string]::IsNullOrWhiteSpace($mainRefForExtPull)) {
            $mainRefForExtPull = $resolvedMainCfgForExt
        }
        Invoke-PullDynamicListMainTablesFromReference -DumpRootFull $autoExtensionDirFull -ReferenceRootFull $resolvedRefRootExt -MainReferenceRootFull $mainRefForExtPull -MainDumpRootFull $SourceDirFull -TimingLabel 'pull-dynamic-list MainTable: расширение'
    }
    $norm = Join-Path -Path $script:ScriptsRoot -ChildPath "Normalize-ConfigurationDump.ps1"
    if (-not (Test-Path -LiteralPath $norm)) {
        throw "Не найден скрипт нормализации: $norm"
    }
    Invoke-NormalizeDumpToLog -ScriptPath $norm -DumpRoot $SourceDir -TimingLabel 'Configuration.xml после DynamicList MainTable: основная КФ'
    if ($null -ne $autoExtensionDirFull) {
        Invoke-NormalizeDumpToLog -ScriptPath $norm -DumpRoot $autoExtensionDirFull -AsConfigurationExtension -TimingLabel 'Configuration.xml после DynamicList MainTable: расширение'
    }
    if (-not [string]::IsNullOrWhiteSpace($resolvedRefRootMain)) {
        Invoke-NormalizeDumpToLog -ScriptPath $norm -DumpRoot $SourceDir -RepairDocumentRegisterRecordsOnly -ReferenceConfigurationRoot $resolvedRefRootMain -TimingLabel 'RegisterRecords документов: основная КФ'
    }
    $maxStubRounds = 3
    for ($round = 1; $round -le $maxStubRounds; $round++) {
        $countRes = Invoke-PythonMetadataChecks -Arguments @('check-dependencies', '--dump-root', $SourceDirFull, '--count-only') -CaptureOutput -TimingLabel ("check-dependencies --count-only: основная КФ, раунд $round/$maxStubRounds")
        if ($countRes.ExitCode -ne 0) {
            throw "Не удалось вычислить количество пропущенных зависимостей (Python), код: $($countRes.ExitCode)"
        }
        $missingCount = 0
        if ($countRes.Output.Count -gt 0) {
            [void][int]::TryParse(($countRes.Output | Select-Object -Last 1).ToString().Trim(), [ref]$missingCount)
        }
        if ($missingCount -le 0) {
            if ($round -eq 1) {
                Write-LogHost "Проверка зависимостей: по подсчёту пропусков нет, автозаглушки не требуются." -ForegroundColor Green
            }
            break
        }
        Write-LogWarning ("Обнаружены пропуски в Configuration.xml (оценка: {0}). Раунд заглушек {1}/{2}: Normalize-ConfigurationDump -EnsureDependencyStubs…" -f $missingCount, $round, $maxStubRounds)
        Invoke-NormalizeDumpToLog -ScriptPath $norm -DumpRoot $SourceDir -EnsureDependencyStubs -ReferenceConfigurationRoot $resolvedRefRootMain -TimingLabel ("автозаглушки зависимостей: основная КФ, раунд $round/$maxStubRounds")
    }
    # MainTable-заглушки документов не должны иметь RegisterRecords (модальные «нет регистратора»).
    if ($null -ne $autoExtensionDirFull) {
        $clr = Invoke-PythonMetadataChecks -Arguments @(
            'clear-register-records-for-main-tables'
            '--dump-root', $SourceDirFull
            '--forms-root', $autoExtensionDirFull
        ) -CaptureOutput -TimingLabel 'RegisterRecords: очистка MainTable документов основной КФ'
        if ($clr.ExitCode -eq 0) {
            foreach ($ln in @($clr.Output)) {
                if ([string]::IsNullOrWhiteSpace($ln)) { continue }
                Write-LogHost $ln -ForegroundColor DarkCyan
            }
        }
    }
    if ($null -ne $autoExtensionDirFull) {
        for ($round = 1; $round -le $maxStubRounds; $round++) {
            $extCountArgs = @('check-dependencies', '--dump-root', $autoExtensionDirFull, '--count-only')
            if (-not [string]::IsNullOrWhiteSpace($resolvedMainCfgForExt)) {
                $extCountArgs += @('--merge-child-keys-from', $resolvedMainCfgForExt)
            }
            $countExt = Invoke-PythonMetadataChecks -Arguments $extCountArgs -CaptureOutput -TimingLabel ("check-dependencies --count-only: расширение, раунд $round/$maxStubRounds")
            if ($countExt.ExitCode -ne 0) {
                throw "Не удалось вычислить количество пропущенных зависимостей расширения (Python), код: $($countExt.ExitCode)"
            }
            $missingExt = 0
            if ($countExt.Output.Count -gt 0) {
                [void][int]::TryParse(($countExt.Output | Select-Object -Last 1).ToString().Trim(), [ref]$missingExt)
            }
            if ($missingExt -le 0) {
                if ($round -eq 1) {
                    Write-LogHost "Проверка зависимостей расширения: по подсчёту пропусков нет." -ForegroundColor Green
                }
                break
            }
            Write-LogWarning ("Пропуски в Configuration.xml расширения (оценка: {0}). Раунд заглушек {1}/{2}…" -f $missingExt, $round, $maxStubRounds)
            Invoke-NormalizeDumpToLog -ScriptPath $norm -DumpRoot $autoExtensionDirFull -AsConfigurationExtension -EnsureDependencyStubs -ReferenceConfigurationRoot $resolvedRefRootExt -MainConfigurationReferenceRoot $resolvedMainCfgForExt -TimingLabel ("автозаглушки зависимостей: расширение, раунд $round/$maxStubRounds")
        }
    }
}

if ($hasDir -and -not $partial -and -not $SkipDependencyChecks) {
    Write-LogHost "Проверка зависимостей выгрузки (strict, Python)…" -ForegroundColor Cyan
    $r = Invoke-PythonMetadataChecks -Arguments @('check-dependencies', '--dump-root', $SourceDirFull, '--strict') -TimingLabel 'check-dependencies --strict: основная выгрузка'
    if ($r.ExitCode -ne 0) {
        throw "Проверка зависимостей Python завершилась с кодом: $($r.ExitCode)"
    }
    if ($null -ne $autoExtensionDirFull) {
        $extStrictArgs = @('check-dependencies', '--dump-root', $autoExtensionDirFull, '--strict')
        if (-not [string]::IsNullOrWhiteSpace($resolvedMainCfgForExt)) {
            $extStrictArgs += @('--merge-child-keys-from', $resolvedMainCfgForExt)
        }
        $re = Invoke-PythonMetadataChecks -Arguments $extStrictArgs -TimingLabel 'check-dependencies --strict: расширение'
        if ($re.ExitCode -ne 0) {
            throw "Проверка зависимостей расширения (Python) завершилась с кодом: $($re.ExitCode)"
        }
    }
}
elseif ($hasDir -and $partial -and -not $SkipDependencyChecks) {
    Write-LogHost "Проверка зависимостей (strict) пропущена: при частичной загрузке (-Files / -ListFile) состав метаданных задаётся ИБ-приёмником." -ForegroundColor DarkGray
}

if ($hasDir -and -not $partial) {
    $repairArgs = [System.Collections.Generic.List[string]]::new()
    $null = $repairArgs.Add('repair-incomplete-stubs')
    $null = $repairArgs.Add('--dump-root')
    $null = $repairArgs.Add($SourceDirFull)
    if (-not [string]::IsNullOrWhiteSpace($resolvedRefRootMain)) {
        $null = $repairArgs.Add('--reference-root')
        $null = $repairArgs.Add($resolvedRefRootMain)
    }
    if (-not [string]::IsNullOrWhiteSpace($script:ResolvedDumpFormatVersion)) {
        $null = $repairArgs.Add('--dump-format-version')
        $null = $repairArgs.Add($script:ResolvedDumpFormatVersion)
    }
    $repairMain = Invoke-PythonMetadataChecks -Arguments @($repairArgs) -CaptureOutput -TimingLabel 'repair-incomplete-stubs: основная выгрузка'
    foreach ($line in @($repairMain.Output)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        Write-LogHost $line -ForegroundColor DarkCyan
    }
    $stripMain = Invoke-PythonMetadataChecks -Arguments @('strip-missing-child-files', '--dump-root', $SourceDirFull) -CaptureOutput -TimingLabel 'strip-missing-child-files: основная выгрузка'
    foreach ($line in @($stripMain.Output)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        Write-LogHost $line -ForegroundColor DarkCyan
    }
    $dangleMain = Invoke-PythonMetadataChecks -Arguments @('strip-dangling-form-refs', '--dump-root', $SourceDirFull) -CaptureOutput -TimingLabel 'strip-dangling-form-refs: основная выгрузка'
    foreach ($line in @($dangleMain.Output)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        Write-LogHost $line -ForegroundColor DarkCyan
    }
    if ($null -ne $autoExtensionDirFull) {
        $repairExtArgs = [System.Collections.Generic.List[string]]::new()
        $null = $repairExtArgs.Add('repair-incomplete-stubs')
        $null = $repairExtArgs.Add('--dump-root')
        $null = $repairExtArgs.Add($autoExtensionDirFull)
        $extRef = $resolvedRefRootExt
        if ([string]::IsNullOrWhiteSpace($extRef)) { $extRef = $resolvedRefRootMain }
        if (-not [string]::IsNullOrWhiteSpace($extRef)) {
            $null = $repairExtArgs.Add('--reference-root')
            $null = $repairExtArgs.Add($extRef)
        }
        if (-not [string]::IsNullOrWhiteSpace($script:ResolvedDumpFormatVersion)) {
            $null = $repairExtArgs.Add('--dump-format-version')
            $null = $repairExtArgs.Add($script:ResolvedDumpFormatVersion)
        }
        $repairExt = Invoke-PythonMetadataChecks -Arguments @($repairExtArgs) -CaptureOutput -TimingLabel 'repair-incomplete-stubs: расширение'
        foreach ($line in @($repairExt.Output)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            Write-LogHost $line -ForegroundColor DarkCyan
        }
        $stripExt = Invoke-PythonMetadataChecks -Arguments @('strip-missing-child-files', '--dump-root', $autoExtensionDirFull) -CaptureOutput -TimingLabel 'strip-missing-child-files: расширение'
        foreach ($line in @($stripExt.Output)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            Write-LogHost $line -ForegroundColor DarkCyan
        }
        $dangleExt = Invoke-PythonMetadataChecks -Arguments @('strip-dangling-form-refs', '--dump-root', $autoExtensionDirFull) -CaptureOutput -TimingLabel 'strip-dangling-form-refs: расширение'
        foreach ($line in @($dangleExt.Output)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            Write-LogHost $line -ForegroundColor DarkCyan
        }
    }
    $chk = Invoke-PythonMetadataChecks -Arguments @('check-child-objects', '--dump-root', $SourceDirFull) -CaptureOutput -TimingLabel 'check-child-objects: основная выгрузка'
    if ($chk.Output.Count -gt 0) {
        foreach ($line in $chk.Output) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            Write-LogWarning $line
        }
    }
    if ($null -ne $autoExtensionDirFull) {
        $chkExt = Invoke-PythonMetadataChecks -Arguments @('check-child-objects', '--dump-root', $autoExtensionDirFull) -CaptureOutput -TimingLabel 'check-child-objects: расширение'
        if ($chkExt.Output.Count -gt 0) {
            foreach ($line in $chkExt.Output) {
                if ([string]::IsNullOrWhiteSpace($line)) { continue }
                Write-LogWarning $line
            }
        }
    }
}

if ($hasF) {
    if (-not (Test-Path -LiteralPath $InfobasePath -PathType Container)) {
        Ensure-Directory -LiteralPath $InfobasePath
        Write-LogHost "Создан каталог ИБ: $InfobasePath (при необходимости инициализируйте базу в конфигураторе)." -ForegroundColor Yellow
    }
}

# Без /Out при /LoadConfigFromFiles текст ошибки конфигуратора не попадает в консоль (только код выхода).
if (
    [string]::IsNullOrWhiteSpace($LogFile) -and
    $hasDir -and -not $partial -and
    $script:SessionLogFile -and
    -not [string]::IsNullOrWhiteSpace($script:SessionLogFile)
) {
    $parent = Split-Path -Parent $script:SessionLogFile
    if (-not [string]::IsNullOrWhiteSpace($parent)) {
        $LogFile = Join-Path $parent '1cv8_designer_load.log'
    }
}

if ($LogFile) {
    Ensure-ParentDirectoryOfFile -FilePath $LogFile
}

Write-SessionLogLine (
    'Примечание: часть сообщений конфигуратора (в т.ч. «Загрузка не должна менять принадлежность основного объекта конфигурации») ' +
    'может отображаться только в модальном окне и не дублироваться в файл /Out. Частые причины: настройки поддержки (Configuration.ParentConfigurations.bin), ' +
    'ConfigDumpInfo.xml; для расширения дополняются теги ObjectBelonging / ConfigurationExtensionPurpose / KeepMapping. По умолчанию скрипт убирает поддержку и ConfigDumpInfo из -SourceDir. ' +
    'Сохранить: -KeepParentConfigurations, -KeepConfigDumpInfo. При -ArchivePath автоудаление не выполняется.'
)

if ($hasDir -and -not $KeepParentConfigurations) {
    $stripMain = (-not $partial) -or (Test-PartialLoadIncludesConfigurationXml -Files $Files -ListFile $ListFile)
    if ($stripMain) {
        Remove-ParentConfigurationsSupportFiles -DumpRootFull $SourceDirFull -ContextLabel 'основная конфигурация'
    }
    if ($null -ne $autoExtensionDirFull) {
        Remove-ParentConfigurationsSupportFiles -DumpRootFull $autoExtensionDirFull -ContextLabel 'расширение'
    }
}

if ($hasDir -and -not $KeepConfigDumpInfo) {
    $stripDumpInfo = (-not $partial) -or (Test-PartialLoadIncludesConfigurationXml -Files $Files -ListFile $ListFile)
    if ($stripDumpInfo) {
        Remove-ConfigDumpInfoFromDumpRoot -DumpRootFull $SourceDirFull -ContextLabel 'основная конфигурация'
    }
    if ($null -ne $autoExtensionDirFull) {
        Remove-ConfigDumpInfoFromDumpRoot -DumpRootFull $autoExtensionDirFull -ContextLabel 'расширение'
    }
}

if ($null -ne $autoExtensionDirFull) {
    if (Repair-ExtensionConfigurationRootObjectBelonging -DumpRootFull $autoExtensionDirFull -ExtensionRootName $script:ResolvedExtensionRootName -AsConfigurationExtension -Quiet) {
        Write-LogHost 'Исправлено: в Configuration.xml расширения проверены/добавлены ObjectBelonging, ConfigurationExtensionPurpose, KeepMapping.' -ForegroundColor Yellow
        Write-SessionLogLine 'Repair-ExtensionConfigurationRoot: дополнены обязательные теги расширения в Configuration.xml перед загрузкой.'
    }
    # Формы расширения: стандартные команды / style / внешние CommandName — всегда до /LoadConfigFromFiles.
    if (Test-Path -LiteralPath (Join-Path $script:ScriptsRoot 'Normalize-ConfigurationDump.ps1')) {
        Invoke-NormalizeDumpToLog -ScriptPath (Join-Path $script:ScriptsRoot 'Normalize-ConfigurationDump.ps1') -DumpRoot $autoExtensionDirFull -RepairExtensionFormsOnly -TimingLabel 'формы расширения: команды/стили перед загрузкой'
    }
}

$argList = [System.Collections.Generic.List[string]]::new()
$null = $argList.Add("DESIGNER")
$null = $argList.Add("/DisableStartupMessages")

if ($hasF) {
    $null = $argList.Add("/F")
    $null = $argList.Add((Resolve-Path -LiteralPath $InfobasePath).Path)
}
if ($hasS) {
    $null = $argList.Add("/S")
    $null = $argList.Add($ServerConnection)
}

$null = $argList.Add("/LoadConfigFromFiles")

if ($hasArc) {
    $null = $argList.Add("-Archive")
    $null = $argList.Add((Resolve-Path -LiteralPath $ArchivePath).Path)
}
else {
    $null = $argList.Add((Resolve-Path -LiteralPath $SourceDir).Path)
}

if ($AllExtensions) {
    $null = $argList.Add("-AllExtensions")
}

if ($Files.Count -gt 0) {
    $null = $argList.Add("-files")
    $null = $argList.Add(($Files -join ","))
}
if (-not [string]::IsNullOrWhiteSpace($ListFile)) {
    if (-not (Test-Path -LiteralPath $ListFile -PathType Leaf)) {
        throw "Не найден файл списка: $ListFile"
    }
    $null = $argList.Add("-listFile")
    $null = $argList.Add((Resolve-Path -LiteralPath $ListFile).Path)
}

if ($partial) {
    $null = $argList.Add("-Format")
    $null = $argList.Add($Format)
}

if ($UpdateConfigDumpInfo) {
    $null = $argList.Add("-updateConfigDumpInfo")
}
if ($NoCheck) {
    $null = $argList.Add("-NoCheck")
}

# /Out: каталог для лога должен существовать
if ($LogFile) {
    $logParent = Split-Path -Parent $LogFile
    if (-not [string]::IsNullOrWhiteSpace($logParent)) {
        Ensure-Directory -LiteralPath $logParent
    }
    $null = $argList.Add("/Out")
    $null = $argList.Add([System.IO.Path]::GetFullPath($LogFile))
}

if ($Visible) {
    $null = $argList.Add("/Visible")
}

# Привести выгрузку к профилю целевого формата (штамп, свойства, mobile, CompatibilityMode).
# Частичная загрузка (-Files / -ListFile): только этот список, без обхода всего SourceDir.
if ($hasDir -and $script:FormatConversionRequested -and -not [string]::IsNullOrWhiteSpace($script:ResolvedDumpFormatVersion)) {
    $swFmt = [System.Diagnostics.Stopwatch]::StartNew()
    if ($partial) {
        $nMain = Repair-ConfigDumpTreeFormatVersion -DumpRootFull $SourceDirFull -DumpFormatVersion $script:ResolvedDumpFormatVersion -Partial -Files $Files -ListFile $ListFile
    }
    else {
        $nMain = Repair-ConfigDumpTreeFormatVersion -DumpRootFull $SourceDirFull -DumpFormatVersion $script:ResolvedDumpFormatVersion
    }
    $nExt = 0
    if ($autoExtensionDirFull -and -not $partial) {
        $nExt = Repair-ConfigDumpTreeFormatVersion -DumpRootFull $autoExtensionDirFull -DumpFormatVersion $script:ResolvedDumpFormatVersion
    }
    $swFmt.Stop()
    Write-LogHost (
        "[TIMING] Repair format→{0}: {1} s; файлов изменено: основная={2}, расширение={3}" -f
        $script:ResolvedDumpFormatVersion,
        ([math]::Round($swFmt.Elapsed.TotalSeconds, 2)),
        $nMain,
        $nExt
    ) -ForegroundColor DarkCyan
}

Complete-LoadConfigurationPreflightTiming

Write-LogHost "Загрузка конфигурации из файлов…" -ForegroundColor Cyan
Write-LogHost ("  1cv8: {0}" -f $PathTo1C)
if ($hasF) { Write-LogHost ("  ИБ (/F): {0}" -f $InfobasePath) }
if ($hasS) { Write-LogHost ("  ИБ (/S): {0}" -f $ServerConnection) }
if ($hasDir) { Write-LogHost ("  Каталог: {0}" -f $SourceDir) }
if ($hasArc) { Write-LogHost ("  Архив: {0}" -f $ArchivePath) }
if ($LogFile) { Write-LogHost ("  Лог: {0}" -f $LogFile) }

$proc = Invoke-DesignerProcessWithTiming -FilePath $PathTo1C -ArgumentList $argList.ToArray() -TimingLabel 'Конфигуратор: /LoadConfigFromFiles (основная конфигурация)'

if ($proc.ExitCode -ne 0) {
    Write-LogHost ("Ошибка загрузки, код выхода: {0}" -f $proc.ExitCode) -ForegroundColor Red
    if ($LogFile -and (Test-Path -LiteralPath $LogFile)) {
        Write-LogPlatformOutTail -LiteralPath $LogFile -TailLines 80
    }
    Write-LogHost (
        "Код 1 от конфигуратора чаще всего — ошибки проверки метаданных (пути к данным в формах, движения, стили), " +
        "а не пропуски в Python check-dependencies. Фрагмент с минимальными заглушками может быть внутренне неполным: " +
        "полная выгрузка (Sync-ConfigDump -Mode FullTree), добор из git (-DepsGitFallback), " +
        "или повторная загрузка с -NoCheck (без проверки; осторожно). Пустая ИБ упрощает полную замену конфигурации."
    ) -ForegroundColor Yellow
    Write-SessionLogLine ("Выход с кодом {0}" -f $proc.ExitCode)
    return $proc.ExitCode
}

Write-LogHost "Загрузка из файлов завершена (код 0)." -ForegroundColor Green

if ($UpdateDatabaseCfg) {
    $argList2 = [System.Collections.Generic.List[string]]::new()
    $null = $argList2.Add("DESIGNER")
    $null = $argList2.Add("/DisableStartupMessages")
    if ($hasF) {
        $null = $argList2.Add("/F")
        $null = $argList2.Add((Resolve-Path -LiteralPath $InfobasePath).Path)
    }
    if ($hasS) {
        $null = $argList2.Add("/S")
        $null = $argList2.Add($ServerConnection)
    }
    $null = $argList2.Add("/UpdateDBCfg")
    if ($LogFile) {
        $null = $argList2.Add("/Out")
        $null = $argList2.Add([System.IO.Path]::GetFullPath($LogFile))
    }
    if ($Visible) {
        $null = $argList2.Add("/Visible")
    }
    $updLabel = if ($null -ne $autoExtensionDirFull) { 'основной конфигурации' } else { 'конфигурации' }
    Write-LogHost ("Обновление конфигурации БД (/UpdateDBCfg), {0}…" -f $updLabel) -ForegroundColor Cyan
    $proc2 = Invoke-DesignerProcessWithTiming -FilePath $PathTo1C -ArgumentList $argList2.ToArray() -TimingLabel ("Конфигуратор: /UpdateDBCfg ({0})" -f $updLabel)
    if ($proc2.ExitCode -ne 0) {
        Write-LogHost ("Ошибка /UpdateDBCfg, код выхода: {0}" -f $proc2.ExitCode) -ForegroundColor Red
        if ($LogFile -and (Test-Path -LiteralPath $LogFile)) {
            Write-LogPlatformOutTail -LiteralPath $LogFile
        }
        Write-SessionLogLine ("Выход с кодом {0}" -f $proc2.ExitCode)
        return $proc2.ExitCode
    }
    Write-LogHost "Обновление конфигурации БД завершено." -ForegroundColor Green
}

$cfgTargetDir = $null
$cfgBaseName = 'Configuration'
if ($hasDir) {
    $srcFull = [System.IO.Path]::GetFullPath((Resolve-Path -LiteralPath $SourceDir).Path)
    $parent = Split-Path -Parent $srcFull
    if ([string]::IsNullOrWhiteSpace($parent)) {
        $cfgTargetDir = $srcFull
    }
    else {
        $cfgTargetDir = $parent
    }
    $leaf = Split-Path -Leaf $srcFull
    if (-not [string]::IsNullOrWhiteSpace($leaf)) {
        $cfgBaseName = $leaf
    }
}
elseif ($hasArc) {
    $arcFull = [System.IO.Path]::GetFullPath((Resolve-Path -LiteralPath $ArchivePath).Path)
    $cfgTargetDir = Split-Path -Parent $arcFull
    $leaf = [System.IO.Path]::GetFileNameWithoutExtension($arcFull)
    if (-not [string]::IsNullOrWhiteSpace($leaf)) {
        $cfgBaseName = $leaf
    }
}
if ([string]::IsNullOrWhiteSpace($cfgTargetDir)) {
    $cfgTargetDir = [System.IO.Path]::GetFullPath(".")
}
Ensure-Directory -LiteralPath $cfgTargetDir

$dumpTs = if ($DumpCfgUniqueName) { Get-Date -Format 'yyyyMMdd_HHmmss' } else { $null }
$extDumpLeaf = if ($null -ne $autoExtensionDirFull) { Split-Path -Leaf $autoExtensionDirFull } else { $null }

if (-not [string]::IsNullOrWhiteSpace($DumpCfgOutPath)) {
    $cfgOutPath = [System.IO.Path]::GetFullPath($DumpCfgOutPath)
    Ensure-ParentDirectoryOfFile -FilePath $cfgOutPath
}
elseif ($null -ne $dumpTs) {
    $cfgOutPath = [System.IO.Path]::Combine($cfgTargetDir, ("{0}_{1}.cf" -f $cfgBaseName, $dumpTs))
}
else {
    $cfgOutPath = [System.IO.Path]::Combine($cfgTargetDir, "$cfgBaseName.cf")
}

$argList3 = [System.Collections.Generic.List[string]]::new()
$null = $argList3.Add("DESIGNER")
$null = $argList3.Add("/DisableStartupMessages")
if ($hasF) {
    $null = $argList3.Add("/F")
    $null = $argList3.Add((Resolve-Path -LiteralPath $InfobasePath).Path)
}
if ($hasS) {
    $null = $argList3.Add("/S")
    $null = $argList3.Add($ServerConnection)
}
$null = $argList3.Add("/DumpCfg")
$null = $argList3.Add($cfgOutPath)
if ($LogFile) {
    $null = $argList3.Add("/Out")
    $null = $argList3.Add([System.IO.Path]::GetFullPath($LogFile))
}
if ($Visible) {
    $null = $argList3.Add("/Visible")
}
Write-LogHost ("Выгрузка основной конфигурации в CF: {0}" -f $cfgOutPath) -ForegroundColor Cyan
$proc3 = Invoke-DesignerProcessWithTiming -FilePath $PathTo1C -ArgumentList $argList3.ToArray() -TimingLabel 'Конфигуратор: /DumpCfg (*.cf основной конфигурации)'
if ($proc3.ExitCode -ne 0) {
    Write-LogHost ("Ошибка /DumpCfg, код выхода: {0}" -f $proc3.ExitCode) -ForegroundColor Red
    Write-LogHost "Частая причина код 1: файл выгрузки занят (ошибка 32 — совместный доступ). Закройте доступ к файлу" -ForegroundColor Yellow
    Write-LogHost "(другой конфигуратор, просмотр в проводнике, антивирус) или выгрузите под другим именем:" -ForegroundColor Yellow
    Write-LogHost "  -DumpCfgUniqueName  или  -DumpCfgOutPath ""D:\work\my.cf""" -ForegroundColor Yellow
    if ($LogFile -and (Test-Path -LiteralPath $LogFile)) {
        Write-LogPlatformOutTail -LiteralPath $LogFile
    }
    Write-SessionLogLine ("Выход с кодом {0}" -f $proc3.ExitCode)
    return $proc3.ExitCode
}
Write-LogHost ("Выгрузка CF завершена: {0}" -f $cfgOutPath) -ForegroundColor Green

if ($null -ne $autoExtensionDirFull) {
    if (-not [string]::IsNullOrWhiteSpace($ExtensionName)) {
        $resolvedExtensionName = $ExtensionName.Trim()
    }
    else {
        $resolvedExtensionName = Get-ConfigurationNameFromDump -DumpRootFull $autoExtensionDirFull
    }
    if ([string]::IsNullOrWhiteSpace($resolvedExtensionName)) {
        throw "Не удалось определить имя расширения: задайте -ExtensionName или Properties/Name в $([System.IO.Path]::Combine($autoExtensionDirFull, 'Configuration.xml'))."
    }
    Write-LogHost ("Загрузка расширения «{0}» из каталога «{1}»…" -f $resolvedExtensionName, (Split-Path -Leaf $autoExtensionDirFull)) -ForegroundColor Cyan
    Write-LogHost ("  Каталог: {0}" -f $autoExtensionDirFull)
    $argListExt = [System.Collections.Generic.List[string]]::new()
    $null = $argListExt.Add("DESIGNER")
    $null = $argListExt.Add("/DisableStartupMessages")
    if ($hasF) {
        $null = $argListExt.Add("/F")
        $null = $argListExt.Add((Resolve-Path -LiteralPath $InfobasePath).Path)
    }
    if ($hasS) {
        $null = $argListExt.Add("/S")
        $null = $argListExt.Add($ServerConnection)
    }
    $null = $argListExt.Add("/LoadConfigFromFiles")
    $null = $argListExt.Add($autoExtensionDirFull)
    $null = $argListExt.Add("-Extension")
    $null = $argListExt.Add($resolvedExtensionName)
    if ($UpdateConfigDumpInfo) {
        $null = $argListExt.Add("-updateConfigDumpInfo")
    }
    if ($NoCheck) {
        $null = $argListExt.Add("-NoCheck")
    }
    if ($LogFile) {
        $null = $argListExt.Add("/Out")
        $null = $argListExt.Add([System.IO.Path]::GetFullPath($LogFile))
    }
    if ($Visible) {
        $null = $argListExt.Add("/Visible")
    }
    $procExtLoad = Invoke-DesignerProcessWithTiming -FilePath $PathTo1C -ArgumentList $argListExt.ToArray() -TimingLabel ("Конфигуратор: /LoadConfigFromFiles -Extension «{0}»" -f $resolvedExtensionName)
    if ($procExtLoad.ExitCode -ne 0) {
        Write-LogHost ("Ошибка загрузки расширения из файлов, код выхода: {0}" -f $procExtLoad.ExitCode) -ForegroundColor Red
        if ($LogFile -and (Test-Path -LiteralPath $LogFile)) {
            Write-LogPlatformOutTail -LiteralPath $LogFile
        }
        Write-SessionLogLine ("Выход с кодом {0}" -f $procExtLoad.ExitCode)
        return $procExtLoad.ExitCode
    }
    Write-LogHost "Загрузка расширения из файлов завершена (код 0)." -ForegroundColor Green

    if ($UpdateDatabaseCfg) {
        $argList2e = [System.Collections.Generic.List[string]]::new()
        $null = $argList2e.Add("DESIGNER")
        $null = $argList2e.Add("/DisableStartupMessages")
        if ($hasF) {
            $null = $argList2e.Add("/F")
            $null = $argList2e.Add((Resolve-Path -LiteralPath $InfobasePath).Path)
        }
        if ($hasS) {
            $null = $argList2e.Add("/S")
            $null = $argList2e.Add($ServerConnection)
        }
        $null = $argList2e.Add("/UpdateDBCfg")
        $null = $argList2e.Add("-Extension")
        $null = $argList2e.Add($resolvedExtensionName)
        if ($LogFile) {
            $null = $argList2e.Add("/Out")
            $null = $argList2e.Add([System.IO.Path]::GetFullPath($LogFile))
        }
        if ($Visible) {
            $null = $argList2e.Add("/Visible")
        }
        Write-LogHost ("Обновление конфигурации БД расширения «{0}» (/UpdateDBCfg -Extension)…" -f $resolvedExtensionName) -ForegroundColor Cyan
        $proc2e = Invoke-DesignerProcessWithTiming -FilePath $PathTo1C -ArgumentList $argList2e.ToArray() -TimingLabel ("Конфигуратор: /UpdateDBCfg -Extension «{0}»" -f $resolvedExtensionName)
        if ($proc2e.ExitCode -ne 0) {
            Write-LogHost ("Ошибка /UpdateDBCfg расширения, код выхода: {0}" -f $proc2e.ExitCode) -ForegroundColor Red
            if ($LogFile -and (Test-Path -LiteralPath $LogFile)) {
                Write-LogPlatformOutTail -LiteralPath $LogFile
            }
            Write-SessionLogLine ("Выход с кодом {0}" -f $proc2e.ExitCode)
            return $proc2e.ExitCode
        }
        Write-LogHost "Обновление конфигурации БД расширения завершено." -ForegroundColor Green
    }

    if ($null -ne $dumpTs) {
        $extOutPath = [System.IO.Path]::Combine($cfgTargetDir, ("{0}_{1}.cfe" -f $extDumpLeaf, $dumpTs))
    }
    else {
        $extOutPath = [System.IO.Path]::Combine($cfgTargetDir, "$extDumpLeaf.cfe")
    }
    Ensure-ParentDirectoryOfFile -FilePath $extOutPath

    $argList3e = [System.Collections.Generic.List[string]]::new()
    $null = $argList3e.Add("DESIGNER")
    $null = $argList3e.Add("/DisableStartupMessages")
    if ($hasF) {
        $null = $argList3e.Add("/F")
        $null = $argList3e.Add((Resolve-Path -LiteralPath $InfobasePath).Path)
    }
    if ($hasS) {
        $null = $argList3e.Add("/S")
        $null = $argList3e.Add($ServerConnection)
    }
    $null = $argList3e.Add("/DumpCfg")
    $null = $argList3e.Add($extOutPath)
    $null = $argList3e.Add("-Extension")
    $null = $argList3e.Add($resolvedExtensionName)
    if ($LogFile) {
        $null = $argList3e.Add("/Out")
        $null = $argList3e.Add([System.IO.Path]::GetFullPath($LogFile))
    }
    if ($Visible) {
        $null = $argList3e.Add("/Visible")
    }
    Write-LogHost ("Выгрузка расширения в CFE: {0}" -f $extOutPath) -ForegroundColor Cyan
    $proc3e = Invoke-DesignerProcessWithTiming -FilePath $PathTo1C -ArgumentList $argList3e.ToArray() -TimingLabel ("Конфигуратор: /DumpCfg -Extension «{0}» (*.cfe)" -f $resolvedExtensionName)
    if ($proc3e.ExitCode -ne 0) {
        Write-LogHost ("Ошибка /DumpCfg расширения, код выхода: {0}" -f $proc3e.ExitCode) -ForegroundColor Red
        Write-LogHost "Частая причина код 1: файл CFE занят (ошибка 32). Используйте -DumpCfgUniqueName." -ForegroundColor Yellow
        if ($LogFile -and (Test-Path -LiteralPath $LogFile)) {
            Write-LogPlatformOutTail -LiteralPath $LogFile
        }
        Write-SessionLogLine ("Выход с кодом {0}" -f $proc3e.ExitCode)
        return $proc3e.ExitCode
    }
    Write-LogHost ("Выгрузка CFE завершена: {0}" -f $extOutPath) -ForegroundColor Green
}

Write-SessionLogLine 'Завершено успешно (код 0).'
Write-LoadConfigurationSessionTotalTiming
return 0
}
