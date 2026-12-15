# Настройки по умолчанию и JSON пользователя (scripts\lib\ui\user.settings.json).
# CLI и UI читают одни и те же ключи; поведение скриптов 1С не задаётся здесь — только пути и флаги запуска.

Set-StrictMode -Version Latest

function Get-ConfigDumpUiSettingsPath {
    [CmdletBinding()]
    param()
    $dir = Join-Path -Path $PSScriptRoot -ChildPath '..\ui'
    return [System.IO.Path]::GetFullPath((Join-Path -Path $dir -ChildPath 'user.settings.json'))
}

function Get-ConfigDumpDefaultSettings {
    [CmdletBinding()]
    param()
    return [ordered]@{
        PathTo1C                      = ''
        InfobasePath                  = ''
        ServerConnection              = ''
        DestRoot                      = ''
        SourceDir                     = ''
        DumpRoot                      = ''
        RepoRoot                      = ''
        MainConfigRootName            = (Get-ConfigDumpDefaultMainConfigRootName)
        ExtensionRootName             = (Get-ConfigDumpDefaultExtensionRootName)
        ExtensionSourceDir            = ''
        ExtensionName                 = ''
        Python                        = 'python'
        PythonPath                    = 'python'
        Commit                        = 'HEAD'
        BatchSize                     = 40
        SessionLogPath                = ''
        DumpCfgOutPath                = ''
        LogFile                       = ''
        ArchivePath                   = ''
        ListFile                      = ''
        ReferenceConfigurationRoot    = ''
        MainConfigurationReferenceRoot = ''
        ConfigName                    = 'FragmentConfiguration'
        ConfigSynonym                 = 'Фрагмент конфигурации'
        CompatibilityMode             = 'Version8_3_27'
        DumpFormatVersion             = ''
        # Экспериментальная конвертация при загрузке. По умолчанию не используется.
        ConvertDumpFormat             = $false
        DependencyStubCascadeMaxRounds = 3
        Format                        = 'Hierarchical'
        Mode                          = 'Incremental'
        Source                        = 'Commit'
    }
}

function Get-ConfigDumpSettingDefinitions {
    [CmdletBinding()]
    param()
    @(
        @{ Name = 'PathTo1C'; Kind = 'pathFile'; Title = '1cv8.exe'; Description = 'Полный путь к платформе 1С (конфигуратор).' }
        @{ Name = 'InfobasePath'; Kind = 'pathDir'; Title = 'Файловая ИБ (/F)'; Description = 'Каталог файловой информационной базы. Пустая строка — если используется только серверная строка /S.' }
        @{ Name = 'ServerConnection'; Kind = 'string'; Title = 'Серверная ИБ (/S)'; Description = 'Строка подключения клиент-серверной базы (/S).' }
        @{ Name = 'DestRoot'; Kind = 'pathDir'; Title = 'Каталог назначения'; Description = 'Куда копируется выгрузка (внутри — каталоги MainConfigRootName и ExtensionRootName).' }
        @{ Name = 'SourceDir'; Kind = 'pathDir'; Title = 'Каталог загрузки в конфигуратор'; Description = 'Иерархическая выгрузка основной конфигурации (Configuration.xml). Обычно DestRoot\<MainConfigRootName>.' }
        @{ Name = 'DumpRoot'; Kind = 'pathDir'; Title = 'Корень выгрузки (нормализация)'; Description = 'Каталог, который обрабатывает Normalize-ConfigurationDump.' }
        @{ Name = 'RepoRoot'; Kind = 'pathDir'; Title = 'Корень git-репозитория'; Description = 'Репозиторий с выгрузкой (.git + каталог MainConfigRootName). Пусто — только если toolkit лежит внутри такого репозитория.' }
        @{ Name = 'MainConfigRootName'; Kind = 'string'; Title = 'Имя каталога основной КФ'; Description = 'Имя корневой папки основной выгрузки в DestRoot / репозитории (по умолчанию Конфигурация).' }
        @{ Name = 'ExtensionRootName'; Kind = 'string'; Title = 'Имя каталога расширения'; Description = 'Имя соседней папки расширения относительно SourceDir / в DestRoot (по умолчанию Расширение). Пусто — не искать автоматически.' }
        @{ Name = 'ExtensionSourceDir'; Kind = 'pathDir'; Title = 'Каталог выгрузки расширения'; Description = 'Явный путь к выгрузке расширения для загрузки. Если задан — имеет приоритет над ExtensionRootName.' }
        @{ Name = 'ExtensionName'; Kind = 'string'; Title = 'Имя расширения в конфигураторе'; Description = 'Значение ключа -Extension. Пусто — взять из Configuration.xml (Properties/Name).' }
        @{ Name = 'Python'; Kind = 'string'; Title = 'Python (синхронизация)'; Description = 'Команда или путь к интерпретатору для sync_configdump.py.' }
        @{ Name = 'PythonPath'; Kind = 'string'; Title = 'Python (проверки и заглушки)'; Description = 'Интерпретатор для metadata_checks.py и stub_dependency_scan.py.' }
        @{ Name = 'Commit'; Kind = 'string'; Title = 'Коммит'; Description = 'Снимок git (по умолчанию HEAD). Для источника WorkingTree не используется при копировании.' }
        @{ Name = 'BatchSize'; Kind = 'int'; Title = 'Размер пакета путей'; Description = 'Сколько путей за один вызов git archive / копирования (лимит командной строки Windows).' }
        @{ Name = 'SessionLogPath'; Kind = 'pathFile'; Title = 'Журнал сессии загрузки'; Description = 'Текстовый журнал Load-ConfigurationFromFiles (дописывается). Пусто — %TEMP%\configdump-load-session.log.' }
        @{ Name = 'DumpCfgOutPath'; Kind = 'pathFile'; Title = 'Путь выгрузки .cf'; Description = 'Полный путь к файлу /DumpCfg основной конфигурации. Пусто — рядом с выгрузкой, имя по каталогу.' }
        @{ Name = 'LogFile'; Kind = 'pathFile'; Title = 'Протокол конфигуратора /Out'; Description = 'Файл /Out платформы. Пусто — рядом с журналом сессии.' }
        @{ Name = 'ArchivePath'; Kind = 'pathFile'; Title = 'ZIP выгрузки'; Description = 'Альтернатива каталогу: архив для /LoadConfigFromFiles -Archive.' }
        @{ Name = 'ListFile'; Kind = 'pathFile'; Title = 'Файл списка частичной загрузки'; Description = 'listFile: UTF-8, по одному пути на строку.' }
        @{ Name = 'ReferenceConfigurationRoot'; Kind = 'pathDir'; Title = 'Эталон полной выгрузки'; Description = 'Полная выгрузка того же типа для заглушек (табличные части Document, реквизиты Catalog).' }
        @{ Name = 'MainConfigurationReferenceRoot'; Kind = 'pathDir'; Title = 'Эталон основной КФ'; Description = 'Для расширения: соседняя Конфигурация как второй эталон.' }
        @{ Name = 'ConfigName'; Kind = 'string'; Title = 'Имя фрагмента'; Description = 'Name в генерируемом Configuration.xml при нормализации.' }
        @{ Name = 'ConfigSynonym'; Kind = 'string'; Title = 'Синоним фрагмента'; Description = 'Синоним (строка ru) в Configuration.xml.' }
        @{ Name = 'CompatibilityMode'; Kind = 'string'; Title = 'Режим совместимости'; Description = 'Properties CompatibilityMode. Пусто при Load — из PathTo1C.' }
        @{ Name = 'DumpFormatVersion'; Kind = 'string'; Title = 'Версия формата XML'; Description = 'MetaDataObject/@version для Normalize. Пусто — штампы файлов, затем умолчание. Релиз PathTo1C используется только экспериментальной конвертацией при загрузке.' }
        @{ Name = 'ConvertDumpFormat'; Kind = 'switch'; Title = 'Конвертировать формат при загрузке (эксперимент)'; Description = 'Экспериментальная функция, по умолчанию выключена. Фрагмент грузится в своём формате, обход XML и convert не запускаются. Включено — привести выгрузку к формату платформы из PathTo1C.' }
        @{ Name = 'DependencyStubCascadeMaxRounds'; Kind = 'int'; Title = 'Раундов каскада заглушек'; Description = 'Сколько проходов EnsureDependencyStubs (1–20, по умолчанию 3).' }
        @{ Name = 'Format'; Kind = 'choice'; Title = 'Формат частичной загрузки'; Description = 'Hierarchical или Plain — только вместе с -Files / -ListFile.'; Choices = @('Hierarchical', 'Plain') }
        @{ Name = 'Mode'; Kind = 'choice'; Title = 'Режим синхронизации'; Description = 'Incremental — объекты из diff; FullTree — полная замена корней (расширение опционально).'; Choices = @('Incremental', 'FullTree') }
        @{ Name = 'Source'; Kind = 'choice'; Title = 'Источник синхронизации'; Description = 'Commit — снимок git; WorkingTree — незафиксированные изменения на диске.'; Choices = @('Commit', 'WorkingTree') }
    )
}

function Read-ConfigDumpSettings {
    [CmdletBinding()]
    param()
    $defaults = Get-ConfigDumpDefaultSettings
    $path = Get-ConfigDumpUiSettingsPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return $defaults
    }
    $raw = [System.IO.File]::ReadAllText($path, [System.Text.UTF8Encoding]::new($false))
    $json = $raw | ConvertFrom-Json
    foreach ($key in @($defaults.Keys)) {
        if ($null -ne $json.PSObject.Properties[$key]) {
            $defaults[$key] = $json.$key
        }
    }
    return $defaults
}

function Save-ConfigDumpSettings {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [System.Collections.IDictionary] $Settings
    )
    $path = Get-ConfigDumpUiSettingsPath
    $dir = Split-Path -Parent -Path $path
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $defaults = Get-ConfigDumpDefaultSettings
    $ordered = [ordered]@{}
    foreach ($key in @($defaults.Keys)) {
        if (Test-ConfigDumpDictionaryKey -Dictionary $Settings -Key $key) {
            $ordered[$key] = $Settings[$key]
        }
        else {
            $ordered[$key] = $defaults[$key]
        }
    }
    $json = $ordered | ConvertTo-Json -Depth 4
    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    [System.IO.File]::WriteAllText($path, $json + [Environment]::NewLine, $utf8Bom)
}

# Универсальная проверка ключа для разных типов словарей (PS 5.1):
#   $PSBoundParameters — PSBoundParametersDictionary (generic Dictionary): IDictionary.Contains реализован
#     явно и PowerShell его не видит, а ContainsKey есть;
#   [ordered]@{} — OrderedDictionary: наоборот, есть Contains, но нет ContainsKey;
#   @{} — Hashtable: есть оба.
function Test-ConfigDumpDictionaryKey {
    param(
        [Parameter(Mandatory = $true)][System.Collections.IDictionary] $Dictionary,
        [Parameter(Mandatory = $true)][string] $Key
    )
    $contains = $Dictionary.GetType().GetMethod(
        'Contains',
        [System.Reflection.BindingFlags]'Public,NonPublic,Instance',
        $null,
        [type[]]@([object]),
        $null)
    if ($null -ne $contains) {
        return [bool]$contains.Invoke($Dictionary, @([object]$Key))
    }
    return [bool]$Dictionary.ContainsKey($Key)
}

# Заполняет незаданные параметры CLI значениями из user.settings.json (fallback для консольных скриптов).
# Явно переданные параметры (ключи $BoundParameters) имеют приоритет и не перезаписываются.
# $AllowEmptySettings — ключи, для которых пустая строка из JSON считается осмысленным значением
# (AllowEmpty: пустая строка в JSON — осознанное значение, в т.ч. отключение автопоиска расширения). Для остальных пустое значение в JSON пропускается.
# $SuppressSettingsWhenBound — hashtable: явный CLI-ключ → список ключей, которые не брать из JSON
#   (асимметрия: SourceDir режет ListFile, но ListFile не режет SourceDir).
# $PathSettingNames — пути из JSON; относительные резолвятся от корня пакета (не трогаем явный CLI).
function Merge-ConfigDumpSettingsIntoBoundParameters {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [System.Collections.IDictionary] $BoundParameters,

        [string[]] $SettingNames,

        [string[]] $AllowEmptySettings = @(),

        [hashtable] $SuppressSettingsWhenBound = @{},

        [string[]] $PathSettingNames = @()
    )
    $splat = @{}
    foreach ($k in @($BoundParameters.Keys)) {
        $splat[$k] = $BoundParameters[$k]
    }

    $blockedFromSettings = @{}
    foreach ($boundKey in @($SuppressSettingsWhenBound.Keys)) {
        if (-not (Test-ConfigDumpDictionaryKey -Dictionary $BoundParameters -Key $boundKey)) {
            continue
        }
        # Пустая строка из UI (AllowEmpty) — не «явный выбор»: не режем альтернативу из JSON.
        $boundVal = $BoundParameters[$boundKey]
        if ($null -eq $boundVal) {
            continue
        }
        if (($boundVal -is [string]) -and [string]::IsNullOrWhiteSpace([string]$boundVal)) {
            continue
        }
        foreach ($blocked in @($SuppressSettingsWhenBound[$boundKey])) {
            if (-not (Test-ConfigDumpDictionaryKey -Dictionary $BoundParameters -Key $blocked)) {
                $blockedFromSettings[$blocked] = $true
            }
        }
    }

    $settings = Read-ConfigDumpSettings
    $pathSet = @{}
    foreach ($p in $PathSettingNames) { $pathSet[$p] = $true }

    foreach ($name in $SettingNames) {
        if ($splat.ContainsKey($name)) {
            continue
        }
        if ($blockedFromSettings.ContainsKey($name)) {
            continue
        }
        if (-not (Test-ConfigDumpDictionaryKey -Dictionary $settings -Key $name)) {
            continue
        }
        $value = $settings[$name]
        $allowEmpty = $AllowEmptySettings -contains $name
        if ($null -eq $value) {
            if ($allowEmpty) { $splat[$name] = '' }
            continue
        }
        if (-not $allowEmpty -and ($value -is [string]) -and [string]::IsNullOrWhiteSpace($value)) {
            continue
        }
        if ($pathSet.ContainsKey($name) -and ($value -is [string])) {
            $value = Resolve-ConfigDumpSettingsPathValue -PathValue ([string]$value)
        }
        $splat[$name] = $value
    }
    return $splat
}

