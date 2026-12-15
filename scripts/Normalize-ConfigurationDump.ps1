<#.SYNOPSIS
    Нормализует «сырую» выгрузку фрагмента конфигурации в файлы (2.x): раскладывает объекты
    по стандартным каталогам и записывает минимальный Configuration.xml только с этими объектами.

.DESCRIPTION
    Скрипт реализует требования по подготовке фрагмента конфигурации к загрузке из файлов.

    Рекурсивно сканирует *.xml, находит корневые дескрипторы метаданных (элемент MetaDataObject),
    определяет тип и имя объекта. Вложенные формы объектов (путь содержит сегмент Forms) не
    считаются отдельными корневыми объектами. Иерархические подсистемы
    (Subsystems/<Родитель>/Subsystems/<Дочерняя>.xml) не поднимаются в корень Subsystems/
    и не попадают в ChildObjects Configuration.xml — только подсистемы верхнего уровня.
    Существующий Configuration.xml в корне перезаписывается. Для выгрузки расширения
    (имя каталога «Расширение» или -AsConfigurationExtension) по умолчанию сохраняются
    uuid корня, InternalInfo и Properties из уже лежащего на диске Configuration.xml — обновляется
    только список ChildObjects. Полная перегенерация идентичности: -ForceNewConfigurationIdentity.

    Кодировка: UTF-8 с BOM (совместимость с Windows PowerShell 5.1 и кириллицей в путях).

    Загрузка подготовленного каталога в ИБ: scripts\Load-ConfigurationFromFiles.ps1 (пакетный режим
    конфигуратора, /LoadConfigFromFiles).

.PARAMETER DumpRoot
    Корень иерархической выгрузки (каталог с Configuration.xml).

.PARAMETER ConfigName
    Имя конфигурации в генерируемом Configuration.xml.

.PARAMETER ConfigSynonym
    Синоним (простая одна строка ru) для Configuration.xml.

.PARAMETER CompatibilityMode
    Режим совместимости в Properties. Пусто / по умолчанию — по целевой версии формата.

.PARAMETER AsConfigurationExtension
    В корневом Configuration.xml записать свойства расширения (ObjectBelonging, ConfigurationExtensionPurpose,
    KeepMapping…). Если не указано, то же включается автоматически для каталога с именем «Расширение».

.PARAMETER ForceNewConfigurationIdentity
    Не сохранять uuid/InternalInfo/Properties из существующего Configuration.xml расширения — сгенерировать
    новый корень как для обычного фрагмента (имя по -ConfigName, по умолчанию FragmentConfiguration).
    Используйте только если намеренно поднимаете новый корень.

.PARAMETER WhatIf
    Показать, что было бы сделано; перенос и запись Configuration.xml не выполняются (ShouldProcess).

.PARAMETER SkipMove
    Только сформировать Configuration.xml по текущему расположению объектов (перенос не выполнять).

.PARAMETER EnsureDependencyStubs
    Один проход по XML фрагмента (до добавления заглушек): собрать ссылки cfg:*, MDObjectRef, from="..."
    и записать недостающие объекты как минимальные синтетические *.xml (новые UUID, без ссылок на другие
    объекты метаданных в теле заглушки).     Каскад: по умолчанию до 3 раундов (настраивается -DependencyStubCascadeMaxRounds). Обогащение из эталона урезается под пути DataPath
    во фрагменте (в том числе цепочки через табличную часть: по Document.xml выясняется CatalogRef колонки,
    затем подтягиваются реквизиты справочника из путей вида Объект.ИмяТЧ.ИмяКолонки.РеквизитСправочника); лишние связи в типах — заглушка xs:string. Для всех типов из карты MdTypeToFolder генерируется минимальная синтетическая
    структура (новые UUID, без ссылок cfg:* в теле, кроме самоссылок в InputByString где неизбежно). Сложные объекты
    могут потребовать доработки вручную перед загрузкой в конфигуратор.
    После записи заглушек по ссылкам Enum.<Имя>.EnumValue.<Значение> дописываются недостающие значения
    в Enums/<Имя>.xml (ошибки вида «Ссылка на неизвестный предопределённый элемент»).
    По тегам цвета (BackColor, TextColor, …) и xsi:type="v8ui:Color" в макетах собираются StyleItem.<Имя>
    (иначе загрузка может дать XDTO «… style … в значение типа Цвет»). Ссылки на шрифты ref="style:…" сюда не
    входят. Для точных цветов скопируйте StyleItems/*.xml из полной выгрузки поверх заглушек.
    Также учитываются <Item>FunctionalOption.…</Item> и команды регистра …StandardCommand.OpenByValue….

    Для каталога «Расширение» (или при -AsConfigurationExtension) в генерируемый Configuration.xml
    добавляются свойства расширения: ObjectBelonging Adopted, ConfigurationExtensionPurpose Customization,
    KeepMappingToExtendedConfigurationObjectsByIDs.

.PARAMETER ReferenceConfigurationRoot
    Необязательный корень полной выгрузки того же типа (эталон для заглушек).
    Если указан, при создании заглушек Document/Catalog из эталона подмешиваются только те TabularSection и реквизиты,
    которые фигурируют во фрагменте по DataPath (остальное не тянется); типы ссылок без объекта в дампе — xs:string.

.PARAMETER MainConfigurationReferenceRoot
    Корень основной конфигурации (выгрузка «Конфигурация») для фрагмента расширения: второй эталон для регистров,
    StyleItem, справочников и карт колонок ТЧ. Если не задан, для «Расширение» или -AsConfigurationExtension
    подставляется соседний каталог «Конфигурация» относительно -DumpRoot.

.PARAMETER SkipRepairExtensionFormsForFileLoad
    Не выполнять постобработку форм расширения для загрузки из файлов (style: темы платформы, типовые Form.Command документа).

.PARAMETER PythonPath
    Интерпретатор Python для stub_dependency_scan.py при -EnsureDependencyStubs / -DependencyStubsOnly (сканирование XML вместо цикла в PowerShell).
    Переменные окружения: CONFIGDUMP_STUB_SCAN_WORKERS (число воркеров), CONFIGDUMP_STUB_SCAN_EXECUTOR=processes (пул процессов вместо потоков по умолчанию).

.EXAMPLE
    .\Normalize-ConfigurationDump.ps1 -DumpRoot "D:\Work\ConfigDumpOut\Конфигурация"

.EXAMPLE
    .\Normalize-ConfigurationDump.ps1 -DumpRoot "D:\Work\ConfigDumpOut\Конфигурация" -WhatIf

.EXAMPLE
    .\Normalize-ConfigurationDump.ps1 -DumpRoot "D:\Work\ConfigDumpOut\Конфигурация" -EnsureDependencyStubs

.EXAMPLE
    Только заглушки зависимостей (для вызова из sync_configdump.py):
    .\Normalize-ConfigurationDump.ps1 -DumpRoot "D:\Work\ConfigDumpOut\Конфигурация" -DependencyStubsOnly

.EXAMPLE
    Фрагмент расширения в каталоге с другим именем — явно как расширение:
    .\Normalize-ConfigurationDump.ps1 -DumpRoot "D:\Work\ConfigDumpOut\MyExt" -AsConfigurationExtension
#>

[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $false)]
    [string] $DumpRoot = "",

    [Parameter(Mandatory = $false)]
    [string] $ConfigName = "FragmentConfiguration",

    [Parameter(Mandatory = $false)]
    [string] $ConfigSynonym = "Фрагмент конфигурации",

    [Parameter(Mandatory = $false)]
    [string] $CompatibilityMode = "Version8_3_27",

    # Версия формата XML (MetaDataObject/@version). Пусто — из PathTo1C, иначе из файлов, иначе значение по умолчанию.
    # См. Get-ConfigDumpFormatVersionForPlatformRelease / Resolve-ConfigDumpFormatVersionFrom1CPath.
    [Parameter(Mandatory = $false)]
    [string] $DumpFormatVersion = '',

    # Путь к 1cv8.exe: если DumpFormatVersion не задан, формат берётся из релиза платформы в пути.
    [Parameter(Mandatory = $false)]
    [string] $PathTo1C = '',

    [switch] $SkipMove,

    [switch] $EnsureDependencyStubs,

    # Только создать недостающие синтетические объекты по ссылкам во фрагменте и выйти (без переноса и без перезаписи Configuration.xml).
    [switch] $DependencyStubsOnly,

    # Восстановить RegisterRecords в Document.xml выгрузки по эталону (только регистры, уже присутствующие во фрагменте).
    [switch] $RepairDocumentRegisterRecordsOnly,

    # Полная выгрузка того же корня (эталон) — для синтетических Document: скопировать TabularSection из эталонного Document.xml с новыми UUID.
    [Parameter(Mandatory = $false)]
    [string] $ReferenceConfigurationRoot = '',

    # Второй эталон — основная КФ (рядом с расширением), для заглушек и проверки цепочек DataPath.
    [Parameter(Mandatory = $false)]
    [string] $MainConfigurationReferenceRoot = '',

    # Сколько раундов каскада при -EnsureDependencyStubs (по умолчанию 3 «звена» транзитивных заглушек).
    [Parameter(Mandatory = $false)]
    [ValidateRange(1, 20)]
    [int] $DependencyStubCascadeMaxRounds = 3,

    # В корневом Configuration.xml добавить свойства расширения (ObjectBelonging, ConfigurationExtensionPurpose, KeepMapping…).
    # По умолчанию включается, если имя каталога выгрузки совпадает с -ExtensionRootName.
    [switch] $AsConfigurationExtension,

    # Для расширения: не подмешивать существующий uuid/InternalInfo/Properties (полная перегенерация корня).
    [switch] $ForceNewConfigurationIdentity,

    [switch] $SkipRepairExtensionFormsForFileLoad,

    # Не подставлять в XML расширения блоки Type у реквизитов ObjectBelonging=Adopted из основной выгрузки (по ExtendedConfigurationObject).
    [switch] $SkipRepairExtensionAdoptedTypesFromMain,

    # Python для stub_dependency_scan.py при каскаде -EnsureDependencyStubs (тяжёлое сканирование XML).
    [Parameter(Mandatory = $false)]
    [string] $PythonPath = 'python',

    # Только починить Form.xml расширения для загрузки из файлов (команды/стили) и выйти.
    [switch] $RepairExtensionFormsOnly,

    # Имя каталога основной выгрузки (для соседнего эталона относительно расширения).
    [Parameter(Mandatory = $false)]
    [string] $MainConfigRootName = '',

    # Имя каталога расширения: при совпадении с leaf(-DumpRoot) включается режим расширения.
    [Parameter(Mandatory = $false)]
    [AllowEmptyString()]
    [string] $ExtensionRootName = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path -Path $PSScriptRoot -ChildPath 'Repair-ExtensionConfigurationRoot.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'lib\powershell\ConfigDump.Defaults.ps1')

# user.settings.json — только при прямом запуске Normalize (не из Load/Sync).
# Вложенный & / CONFIGDUMP_NO_USER_SETTINGS=1 → не подмешиваем ConfigName/эталоны из JSON.
$settingsFromFile = @{}
if (Test-ConfigDumpShouldApplyUserSettings -Invocation $MyInvocation) {
    $settingsFromFile = Read-ConfigDumpUserSettingsFile
    if (-not $PSBoundParameters.ContainsKey('DumpRoot') -and $settingsFromFile.ContainsKey('DumpRoot') -and -not [string]::IsNullOrWhiteSpace([string]$settingsFromFile['DumpRoot'])) {
        $DumpRoot = Resolve-ConfigDumpSettingsPathValue -PathValue ([string]$settingsFromFile['DumpRoot'])
    }
    if (-not $PSBoundParameters.ContainsKey('ReferenceConfigurationRoot') -and $settingsFromFile.ContainsKey('ReferenceConfigurationRoot') -and -not [string]::IsNullOrWhiteSpace([string]$settingsFromFile['ReferenceConfigurationRoot'])) {
        $ReferenceConfigurationRoot = Resolve-ConfigDumpSettingsPathValue -PathValue ([string]$settingsFromFile['ReferenceConfigurationRoot'])
    }
    if (-not $PSBoundParameters.ContainsKey('MainConfigurationReferenceRoot') -and $settingsFromFile.ContainsKey('MainConfigurationReferenceRoot') -and -not [string]::IsNullOrWhiteSpace([string]$settingsFromFile['MainConfigurationReferenceRoot'])) {
        $MainConfigurationReferenceRoot = Resolve-ConfigDumpSettingsPathValue -PathValue ([string]$settingsFromFile['MainConfigurationReferenceRoot'])
    }
    if (-not $PSBoundParameters.ContainsKey('ConfigName') -and $settingsFromFile.ContainsKey('ConfigName') -and -not [string]::IsNullOrWhiteSpace([string]$settingsFromFile['ConfigName'])) {
        $ConfigName = [string]$settingsFromFile['ConfigName']
    }
    if (-not $PSBoundParameters.ContainsKey('ConfigSynonym') -and $settingsFromFile.ContainsKey('ConfigSynonym') -and -not [string]::IsNullOrWhiteSpace([string]$settingsFromFile['ConfigSynonym'])) {
        $ConfigSynonym = [string]$settingsFromFile['ConfigSynonym']
    }
    if (-not $PSBoundParameters.ContainsKey('CompatibilityMode') -and $settingsFromFile.ContainsKey('CompatibilityMode') -and -not [string]::IsNullOrWhiteSpace([string]$settingsFromFile['CompatibilityMode'])) {
        $CompatibilityMode = [string]$settingsFromFile['CompatibilityMode']
    }
    if (-not $PSBoundParameters.ContainsKey('DumpFormatVersion') -and $settingsFromFile.ContainsKey('DumpFormatVersion') -and -not [string]::IsNullOrWhiteSpace([string]$settingsFromFile['DumpFormatVersion'])) {
        $DumpFormatVersion = [string]$settingsFromFile['DumpFormatVersion']
    }
    if (-not $PSBoundParameters.ContainsKey('PathTo1C') -and $settingsFromFile.ContainsKey('PathTo1C') -and -not [string]::IsNullOrWhiteSpace([string]$settingsFromFile['PathTo1C'])) {
        $PathTo1C = Resolve-ConfigDumpSettingsPathValue -PathValue ([string]$settingsFromFile['PathTo1C'])
    }
    if (-not $PSBoundParameters.ContainsKey('PythonPath') -and $settingsFromFile.ContainsKey('PythonPath') -and -not [string]::IsNullOrWhiteSpace([string]$settingsFromFile['PythonPath'])) {
        $PythonPath = [string]$settingsFromFile['PythonPath']
    }
    if (-not $PSBoundParameters.ContainsKey('MainConfigRootName') -and $settingsFromFile.ContainsKey('MainConfigRootName') -and -not [string]::IsNullOrWhiteSpace([string]$settingsFromFile['MainConfigRootName'])) {
        $MainConfigRootName = [string]$settingsFromFile['MainConfigRootName']
    }
    if (-not $PSBoundParameters.ContainsKey('ExtensionRootName') -and $settingsFromFile.ContainsKey('ExtensionRootName')) {
        $ExtensionRootName = if ($null -eq $settingsFromFile['ExtensionRootName']) { '' } else { [string]$settingsFromFile['ExtensionRootName'] }
    }
}

if ([string]::IsNullOrWhiteSpace($MainConfigRootName)) {
    $MainConfigRootName = Get-ConfigDumpDefaultMainConfigRootName
}
else {
    $MainConfigRootName = $MainConfigRootName.Trim()
}
# Не передан → дефолт имени папки расширения; явная пустая строка → не считать dump расширением по имени.
if (-not $PSBoundParameters.ContainsKey('ExtensionRootName') -and -not $settingsFromFile.ContainsKey('ExtensionRootName')) {
    $ExtensionRootName = Get-ConfigDumpDefaultExtensionRootName
}
else {
    $ExtensionRootName = if ($null -eq $ExtensionRootName) { '' } else { $ExtensionRootName.Trim() }
}
$script:MainConfigRootName = $MainConfigRootName
$script:ExtensionRootName = $ExtensionRootName

# Версия формата выгрузки для генерируемых XML (заглушки / Configuration.xml).
# Приоритет: явный DumpFormatVersion → релиз платформы из PathTo1C → штампы в файлах → умолчание.
if ([string]::IsNullOrWhiteSpace($DumpFormatVersion) -and -not [string]::IsNullOrWhiteSpace($PathTo1C)) {
    $DumpFormatVersion = Resolve-ConfigDumpFormatVersionFrom1CPath -PathTo1C $PathTo1C
}
if ([string]::IsNullOrWhiteSpace($DumpFormatVersion)) {
    $DumpRootForFmt = if (-not [string]::IsNullOrWhiteSpace($DumpRoot)) {
        try { [System.IO.Path]::GetFullPath($DumpRoot) } catch { $DumpRoot }
    } else { '' }
    if (-not [string]::IsNullOrWhiteSpace($DumpRootForFmt)) {
        $DumpFormatVersion = Find-ConfigDumpFormatVersionInDumpRoot -DumpRootFull $DumpRootForFmt
    }
}
if ([string]::IsNullOrWhiteSpace($DumpFormatVersion)) {
    $DumpFormatVersion = Get-ConfigDumpDefaultDumpFormatVersion
}
else {
    $DumpFormatVersion = $DumpFormatVersion.Trim()
}
$script:DumpFormatVersion = $DumpFormatVersion

$script:FormatProfile = Get-ConfigDumpFormatProfileDefaults -DumpFormatVersion $DumpFormatVersion
# CompatibilityMode по умолчанию — из профиля формата, если параметр не задан явно.
if (-not $PSBoundParameters.ContainsKey('CompatibilityMode') -and -not ($settingsFromFile.ContainsKey('CompatibilityMode') -and -not [string]::IsNullOrWhiteSpace([string]$settingsFromFile['CompatibilityMode']))) {
    $CompatibilityMode = [string]$script:FormatProfile.CompatibilityMode
}
Write-Host ("DumpFormatVersion={0}; CompatibilityMode={1} (profile {2}–{3})" -f $script:DumpFormatVersion, $CompatibilityMode, (Get-ConfigDumpSupportedDumpFormatVersionRange).Min, (Get-ConfigDumpSupportedDumpFormatVersionRange).Max) -ForegroundColor DarkGray
if (-not (Test-ConfigDumpFormatVersionSupported -DumpFormatVersion $script:DumpFormatVersion)) {
    Write-Warning ("Формат {0} вне проверенного диапазона toolkit {1}–{2}; генерация/repair по ближайшим правилам профиля." -f $script:DumpFormatVersion, (Get-ConfigDumpSupportedDumpFormatVersionRange).Min, (Get-ConfigDumpSupportedDumpFormatVersionRange).Max)
}

# Тип элемента метаданных (имя тега под MetaDataObject) -> каталог выгрузки конфигурации
$script:MdTypeToFolder = @{
    'AccountingRegister'           = 'AccountingRegisters'
    'AccumulationRegister'         = 'AccumulationRegisters'
    'Bot'                          = 'Bots'
    'BusinessProcess'              = 'BusinessProcesses'
    'CalculationRegister'          = 'CalculationRegisters'
    'Catalog'                      = 'Catalogs'
    'ChartOfAccounts'              = 'ChartsOfAccounts'
    'ChartOfCalculationTypes'      = 'ChartsOfCalculationTypes'
    'ChartOfCharacteristicTypes'   = 'ChartsOfCharacteristicTypes'
    'CommandGroup'                 = 'CommandGroups'
    'CommonAttribute'              = 'CommonAttributes'
    'CommonCommand'                = 'CommonCommands'
    'CommonForm'                   = 'CommonForms'
    'CommonModule'                 = 'CommonModules'
    'CommonPicture'                = 'CommonPictures'
    'CommonTemplate'               = 'CommonTemplates'
    'Constant'                     = 'Constants'
    'DataProcessor'                = 'DataProcessors'
    'DefinedType'                  = 'DefinedTypes'
    'DocumentJournal'              = 'DocumentJournals'
    'DocumentNumerator'            = 'DocumentNumerators'
    'Document'                     = 'Documents'
    'Enum'                         = 'Enums'
    'EventSubscription'            = 'EventSubscriptions'
    'ExchangePlan'                 = 'ExchangePlans'
    'ExternalDataSource'           = 'ExternalDataSources'
    'FilterCriterion'              = 'FilterCriteria'
    'FunctionalOption'             = 'FunctionalOptions'
    'FunctionalOptionsParameter'   = 'FunctionalOptionsParameters'
    'HTTPService'                  = 'HTTPServices'
    'InformationRegister'        = 'InformationRegisters'
    'IntegrationService'           = 'IntegrationServices'
    'Language'                     = 'Languages'
    'Report'                       = 'Reports'
    'Role'                         = 'Roles'
    'ScheduledJob'                 = 'ScheduledJobs'
    'Sequence'                     = 'Sequences'
    'SessionParameter'             = 'SessionParameters'
    'SettingsStorage'              = 'SettingsStorages'
    'Style'                        = 'Styles'
    'StyleItem'                    = 'StyleItems'
    'Subsystem'                    = 'Subsystems'
    'Task'                         = 'Tasks'
    'WebService'                   = 'WebServices'
    'WebSocketClient'              = 'WebSocketClients'
    'WSReference'                  = 'WSReferences'
    'XDTOPackage'                  = 'XDTOPackages'
}

# Имена элементов стиля платформы (style:…) — не создаём StyleItem-заглушки (недопустимое имя в КД).
$script:PlatformBuiltinStyleItemNames = @{}
foreach ($bn in @(
        'SpecialTextColor',
        'SpecialBackColor',
        'SpecialBorderColor',
        'SpecialBackgroundColor',
        'BorderColor',
        'FormBackColor',
        'ButtonBackColor',
        'FormTextColor',
        'NegativeTextColor',
        'PositiveTextColor',
        'TextColor',
        'HyperlinkColor'
    )) {
    $script:PlatformBuiltinStyleItemNames[$bn] = $true
}

$script:StubMainConfigurationReferenceRoot = ''

# Кэш для каскада заглушек: повторный разбор одного и того же haystack / карта колонок ТЧ документов.
$script:StubDataPathMruText = $null
$script:StubDataPathMruSet = $null
$script:StubTsColMapKey = $null
$script:StubTsColMapValue = $null

# Префикс в cfg:DocumentRef.Имя -> тег метаданных (как в MetaDataObject / ChildObjects)
$script:CfRefPrefixToMdTag = @{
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
    'InformationRegisterRecord'     = 'InformationRegister'
    'AccumulationRegisterRecord'    = 'AccumulationRegister'
    'AccountingRegisterRecord'      = 'AccountingRegister'
    'CalculationRegisterRecord'     = 'CalculationRegister'
}

# Ключевые слова языка запросов 1С/EN -> тег метаданных.
$script:QueryRefPrefixToMdTag = @{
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

function Resolve-CfgRefPrefixToMdTag {
    param([string]$Prefix)
    if ([string]::IsNullOrWhiteSpace($Prefix)) { return $null }
    if ($script:CfRefPrefixToMdTag.ContainsKey($Prefix)) {
        return $script:CfRefPrefixToMdTag[$Prefix]
    }

    # Частый случай: префикс уже равен имени типа метаданных.
    if ($script:MdTypeToFolder.ContainsKey($Prefix)) { return $Prefix }

    # Универсальные суффиксы сгенерированных типов 1С.
    foreach ($suffix in @(
            'Object', 'Ref', 'Selection', 'List', 'Manager',
            'Record', 'RecordSet', 'RecordKey', 'RecordManager', 'ExtDimensions'
        )) {
        if ($Prefix.EndsWith($suffix, [System.StringComparison]::Ordinal)) {
            $base = $Prefix.Substring(0, $Prefix.Length - $suffix.Length)
            if ($script:MdTypeToFolder.ContainsKey($base)) { return $base }
        }
    }

    # Специальные технические имена типов.
    if ($Prefix -eq 'BusinessProcessRoutePointRef') { return 'BusinessProcess' }
    if ($Prefix -eq 'ConstantValueManager' -or $Prefix -eq 'ConstantValueKey') { return 'Constant' }
    if ($Prefix -eq 'FilterCriterionManager' -or $Prefix -eq 'FilterCriterionList') { return 'FilterCriterion' }
    if ($Prefix -eq 'Characteristic') { return 'ChartOfCharacteristicTypes' }
    if ($Prefix -eq 'RecalculationsManager') { return 'CalculationRegister' }

    return $null
}

# Порядок ChildObjects как в выгрузке платформы (golden 2.13–2.20; WebSocketClient с 2.20).
# Один список и для пересборки по файлам, и для обычного Normalize: Load пишет Configuration.xml
# этим путём, без -DependencyStubsOnly. Каталога нет в списке — индекс 1000 и тип уезжает в конец.
$script:ConfigChildTagOrder = @(
    'Language', 'Subsystem', 'StyleItem', 'Style', 'CommonPicture', 'SessionParameter', 'Role',
    'CommonTemplate', 'FilterCriterion', 'CommonModule', 'CommonAttribute', 'ExchangePlan',
    'XDTOPackage', 'WebService', 'HTTPService', 'WSReference', 'WebSocketClient',
    'EventSubscription', 'ScheduledJob', 'SettingsStorage', 'FunctionalOption',
    'FunctionalOptionsParameter', 'DefinedType', 'Bot', 'CommonCommand', 'CommandGroup',
    'Constant', 'CommonForm', 'Catalog', 'Document', 'DocumentNumerator', 'Sequence',
    'DocumentJournal', 'Enum', 'Report', 'DataProcessor', 'InformationRegister',
    'AccumulationRegister', 'ChartOfCharacteristicTypes', 'ChartOfAccounts', 'AccountingRegister',
    'ChartOfCalculationTypes', 'CalculationRegister', 'BusinessProcess', 'Task',
    'ExternalDataSource', 'IntegrationService'
)
$script:FolderOrder = @(
    foreach ($tag in $script:ConfigChildTagOrder) {
        $folder = [string]$script:MdTypeToFolder[$tag]
        if ([string]::IsNullOrWhiteSpace($folder)) {
            throw "Нет каталога для типа ChildObjects: $tag"
        }
        $folder
    }
)

function Get-FolderOrderIndex {
    param([string] $FolderName)
    $i = [array]::IndexOf($script:FolderOrder, $FolderName)
    if ($i -lt 0) { return 1000 }
    return $i
}

# Первый дочерний <Name> непосредственно в <Properties> (потоковое чтение, без DOM).
function Get-ObjectNameFromPropertiesReader {
    param(
        [Parameter(Mandatory)][System.Xml.XmlReader]$Reader,
        [Parameter(Mandatory)][int]$PropertiesDepth
    )
    while ($Reader.Read()) {
        if ($Reader.NodeType -eq [System.Xml.XmlNodeType]::EndElement -and $Reader.LocalName -eq 'Properties' -and $Reader.Depth -eq $PropertiesDepth) {
            return $null
        }
        if ($Reader.NodeType -eq [System.Xml.XmlNodeType]::Element -and $Reader.LocalName -eq 'Name' -and $Reader.Depth -eq ($PropertiesDepth + 1)) {
            if ($Reader.IsEmptyElement) { return '' }
            return $Reader.ReadElementContentAsString().Trim()
        }
    }
    return $null
}

function Test-IsNestedObjectFormPath {
    param([string] $FullPath)
    $parts = $FullPath -split '[\\/]'
    for ($i = 0; $i -lt $parts.Length; $i++) {
        if ($parts[$i] -eq 'Forms' -and $i -gt 0) {
            $prev = $parts[$i - 1]
            if ($prev -ne 'CommonForms') { return $true }
        }
    }
    return $false
}

function Read-MetaDescriptor {
    param([string] $XmlPath)
    # Тысячи Form.xml под объектами — не открываем чтение файла.
    if (Test-IsNestedObjectFormPath -FullPath $XmlPath) { return $null }
    try {
        $settings = [System.Xml.XmlReaderSettings]::new()
        $settings.IgnoreWhitespace = $true
        $settings.IgnoreComments = $true
        $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
        $settings.XmlResolver = $null
        $reader = [System.Xml.XmlReader]::Create($XmlPath, $settings)
        try {
            while ($reader.Read()) {
                if ($reader.NodeType -ne [System.Xml.XmlNodeType]::Element -or $reader.LocalName -ne 'MetaDataObject') { continue }
                if (-not $reader.Read()) { return $null }
                while ($reader.NodeType -ne [System.Xml.XmlNodeType]::Element) {
                    if (-not $reader.Read()) { return $null }
                }
                $mdType = $reader.LocalName
                if ($mdType -eq 'Configuration') { return $null }
                # Вложенные макеты обработок/отчётов (не общие шаблоны — у них тип CommonTemplate)
                if ($mdType -eq 'Template') { return $null }
                if (-not $script:MdTypeToFolder.ContainsKey($mdType)) {
                    Write-Warning "Неизвестный тип метаданных '$mdType' в файле $XmlPath — пропуск."
                    return $null
                }
                $typeDepth = $reader.Depth
                $name = $null
                while ($reader.Read()) {
                    if ($reader.NodeType -eq [System.Xml.XmlNodeType]::EndElement -and $reader.LocalName -eq $mdType -and $reader.Depth -eq $typeDepth) {
                        break
                    }
                    if ($reader.NodeType -eq [System.Xml.XmlNodeType]::Element -and $reader.LocalName -eq 'Properties' -and $reader.Depth -eq ($typeDepth + 1)) {
                        $propsDepth = $reader.Depth
                        $name = Get-ObjectNameFromPropertiesReader -Reader $reader -PropertiesDepth $propsDepth
                        break
                    }
                }
                if ([string]::IsNullOrWhiteSpace($name)) { return $null }
                return [pscustomobject]@{
                    MdType     = $mdType
                    Name       = $name
                    MainFile   = [System.IO.FileInfo]::new($XmlPath)
                    FolderName = $script:MdTypeToFolder[$mdType]
                    ChildTag   = $mdType
                }
            }
        }
        finally {
            $reader.Dispose()
        }
    }
    catch {
        return $null
    }
    return $null
}

function Get-RelPath {
    param(
        [string] $Root,
        [string] $Path
    )
    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $pathFull = [System.IO.Path]::GetFullPath($Path)
    if (-not $pathFull.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $null
    }
    $rest = $pathFull.Substring($rootFull.Length).TrimStart('\', '/')
    return $rest
}

function Test-IsHierarchicalSubsystemXmlPath {
    param(
        [string] $DumpRootFull,
        [string] $XmlFullPath
    )
    # Subsystems/<Parent>/Subsystems/<Child>.xml (+ глубже) — штатная иерархия 1С, не «плоский» объект.
    $rel = Get-RelPath -Root $DumpRootFull -Path $XmlFullPath
    if ([string]::IsNullOrWhiteSpace($rel)) { return $false }
    return [bool]($rel -match '(?i)^Subsystems[/\\][^/\\]+[/\\]Subsystems[/\\]')
}

function Resolve-MovePlan {
    param(
        [pscustomobject] $Desc,
        [string] $DumpRootFull
    )
    $N = $Desc.Name
    $f = $Desc.MainFile
    $targetDir = [System.IO.Path]::Combine($DumpRootFull, $Desc.FolderName)
    $targetXml = [System.IO.Path]::Combine($targetDir, "$N.xml")
    $targetSub = [System.IO.Path]::Combine($targetDir, $N)

    if ($Desc.MdType -eq 'Subsystem' -and (Test-IsHierarchicalSubsystemXmlPath -DumpRootFull $DumpRootFull -XmlFullPath $f.FullName)) {
        return [pscustomobject]@{
            Mode       = 'Keep'
            ParentDir  = $f.DirectoryName
            SourceXml  = $f.FullName
            SourceSub  = [System.IO.Path]::Combine($f.DirectoryName, $N)
            TargetXml  = $f.FullName
            TargetSub  = [System.IO.Path]::Combine($f.DirectoryName, $N)
            TargetDir  = $f.DirectoryName
        }
    }

    $parent = $f.DirectoryName
    $isNested = ($f.Name -eq "$N.xml") -and ($f.Directory.Name -eq $N)

    if ($isNested) {
        return [pscustomobject]@{
            Mode       = 'Nested'
            InnerDir   = $parent
            TargetXml  = $targetXml
            TargetSub  = $targetSub
            TargetDir  = $targetDir
        }
    }
    if ($f.Name -ne "$N.xml") {
        Write-Warning "Имя файла не $N.xml для объекта $N ($($f.FullName)) — перенос по соглашению 1С может быть неполным."
    }
    return [pscustomobject]@{
        Mode       = 'Flat'
        ParentDir  = $parent
        SourceXml  = $f.FullName
        SourceSub  = [System.IO.Path]::Combine($parent, $N)
        TargetXml  = $targetXml
        TargetSub  = $targetSub
        TargetDir  = $targetDir
    }
}

function Move-ObjectBundle {
    param(
        [pscustomobject] $Plan,
        [pscustomobject] $Desc
    )
    if (-not (Test-Path -LiteralPath $Plan.TargetDir)) {
        if ($PSCmdlet.ShouldProcess($Plan.TargetDir, 'Создать каталог типа')) {
            New-Item -ItemType Directory -Path $Plan.TargetDir -Force | Out-Null
        }
    }

    if ($Plan.Mode -eq 'Nested') {
        $inner = $Plan.InnerDir
        $mainInInner = [System.IO.Path]::Combine($inner, "$($Desc.Name).xml")
        if (-not (Test-Path -LiteralPath $mainInInner)) {
            throw "Ожидался $mainInInner"
        }
        if ($PSCmdlet.ShouldProcess($mainInInner, "Переместить в $($Plan.TargetXml)")) {
            if (Test-Path -LiteralPath $Plan.TargetXml) {
                throw "Целевой файл уже существует: $($Plan.TargetXml)"
            }
            Move-Item -LiteralPath $mainInInner -Destination $Plan.TargetXml
        }
        $rest = Get-ChildItem -LiteralPath $inner -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne "$($Desc.Name).xml" }
        foreach ($item in $rest) {
            if ($PSCmdlet.ShouldProcess($item.FullName, "Переместить в $($Plan.TargetSub)")) {
                if (-not (Test-Path -LiteralPath $Plan.TargetSub)) {
                    New-Item -ItemType Directory -Path $Plan.TargetSub -Force | Out-Null
                }
                $dest = [System.IO.Path]::Combine($Plan.TargetSub, $item.Name)
                if (Test-Path -LiteralPath $dest) {
                    throw "Конфликт при переносе: $dest уже существует"
                }
                Move-Item -LiteralPath $item.FullName -Destination $dest
            }
        }
        if ($PSCmdlet.ShouldProcess($inner, 'Удалить пустой каталог после переноса')) {
            $left = @(Get-ChildItem -LiteralPath $inner -Force -ErrorAction SilentlyContinue)
            if ($left.Count -eq 0) {
                Remove-Item -LiteralPath $inner -Force -Recurse
            }
        }
        return
    }

    # Flat
    if (Test-Path -LiteralPath $Plan.SourceXml) {
        if ($PSCmdlet.ShouldProcess($Plan.SourceXml, "Переместить в $($Plan.TargetXml)")) {
            if (([System.IO.Path]::GetFullPath($Plan.SourceXml) -ne [System.IO.Path]::GetFullPath($Plan.TargetXml)) -and (Test-Path -LiteralPath $Plan.TargetXml)) {
                throw "Целевой файл уже существует: $($Plan.TargetXml)"
            }
            if ([System.IO.Path]::GetFullPath($Plan.SourceXml) -ne [System.IO.Path]::GetFullPath($Plan.TargetXml)) {
                Move-Item -LiteralPath $Plan.SourceXml -Destination $Plan.TargetXml
            }
        }
    }
    if (Test-Path -LiteralPath $Plan.SourceSub) {
        $sameSub = [System.IO.Path]::GetFullPath($Plan.SourceSub) -eq [System.IO.Path]::GetFullPath($Plan.TargetSub)
        if (-not $sameSub) {
            if ($PSCmdlet.ShouldProcess($Plan.SourceSub, "Переместить в $($Plan.TargetSub)")) {
                if (Test-Path -LiteralPath $Plan.TargetSub) {
                    throw "Целевой каталог уже существует: $($Plan.TargetSub) — объедините вручную или удалите дубликат."
                }
                Move-Item -LiteralPath $Plan.SourceSub -Destination $Plan.TargetSub
            }
        }
    }
}

function Split-LeadingMdTypeAndName {
    param([string]$QualifiedRef)
    if ([string]::IsNullOrWhiteSpace($QualifiedRef)) { return $null, $null }
    $q = $QualifiedRef.Trim()
    $idx = $q.IndexOf('.')
    if ($idx -lt 1) { return $null, $null }
    $tag = $q.Substring(0, $idx)
    $tail = $q.Substring($idx + 1)
    $idx2 = $tail.IndexOf('.')
    $name = if ($idx2 -ge 0) { $tail.Substring(0, $idx2) } else { $tail }
    if ([string]::IsNullOrWhiteSpace($name)) { return $null, $null }
    if (-not $script:MdTypeToFolder.ContainsKey($tag)) { return $null, $null }
    return $tag, $name
}

function Test-MetadataObjectPresentInDump {
    param([string]$DumpRootFull, [string]$MdTag, [string]$ObjName)
    if (-not $script:MdTypeToFolder.ContainsKey($MdTag)) { return $false }
    $dirName = $script:MdTypeToFolder[$MdTag]
    $path = [System.IO.Path]::Combine($DumpRootFull, $dirName, "$ObjName.xml")
    return (Test-Path -LiteralPath $path)
}

function Add-MetadataPairToTable {
    param([hashtable]$Tbl, [string]$MdTag, [string]$ObjName)
    if ($null -eq $Tbl) { return }
    if ([string]::IsNullOrWhiteSpace($MdTag) -or [string]::IsNullOrWhiteSpace($ObjName)) { return }
    if (-not $script:MdTypeToFolder.ContainsKey($MdTag)) { return }
    $Tbl["$MdTag|$ObjName"] = $true
}

function Expand-MetadataReferencesInText {
    param(
        [string]$Text,
        [hashtable]$IntoTable
    )
    if ($null -eq $IntoTable) {
        throw 'Expand-MetadataReferencesInText: IntoTable не задан.'
    }
    # Динамический список: отдельный проход по QueryText (совпадает с полным текстом формы, но фиксирует намерение).
    foreach ($m in [regex]::Matches($Text, '(?is)<Settings[^>]*xsi:type\s*=\s*"DynamicList"[^>]*>.*?<QueryText>(.*?)</QueryText>')) {
        $qFrag = $m.Groups[1].Value
        if ($qFrag.Length -gt 0) {
            Expand-MetadataReferencesInText -Text $qFrag -IntoTable $IntoTable
        }
    }
    foreach ($m in [regex]::Matches($Text, '<MainTable>\s*([^<]+?)\s*</MainTable>')) {
        $t, $nm = Split-LeadingMdTypeAndName $m.Groups[1].Value.Trim()
        if ($t -and $nm) { Add-MetadataPairToTable -Tbl $IntoTable -MdTag $t -ObjName $nm }
    }
    # cfg: — стандартный префикс; dNNpNN: — namespace-префикс current-config у ссылок на типы.
    $rxCfg = [regex]'(?:cfg|d\d+p\d+):(\w+)\.(\w+)'
    foreach ($m in $rxCfg.Matches($Text)) {
        $p = $m.Groups[1].Value
        $n = $m.Groups[2].Value
        $t = Resolve-CfgRefPrefixToMdTag -Prefix $p
        if ($t) {
            Add-MetadataPairToTable -Tbl $IntoTable -MdTag $t -ObjName $n
        }
    }
    foreach ($pat in @(
            'xsi:type="xr:MDObjectRef">\s*([^<]+?)\s*<',
            '<xr:Item[^>]*xsi:type="xr:MDObjectRef"[^>]*>\s*([^<]+?)\s*</xr:Item>',
            'MDObjectRef">([^<]+)<'
        )) {
        foreach ($m in [regex]::Matches($Text, $pat)) {
            $t, $nm = Split-LeadingMdTypeAndName $m.Groups[1].Value.Trim()
            if ($t -and $nm) { Add-MetadataPairToTable -Tbl $IntoTable -MdTag $t -ObjName $nm }
        }
    }
    foreach ($m in [regex]::Matches($Text, 'from="([^"]+)"')) {
        $t, $nm = Split-LeadingMdTypeAndName $m.Groups[1].Value.Trim()
        if ($t -and $nm) { Add-MetadataPairToTable -Tbl $IntoTable -MdTag $t -ObjName $nm }
    }
    foreach ($m in [regex]::Matches($Text, '<xr:Ref>\s*([^<]+?)\s*</xr:Ref>')) {
        $t, $nm = Split-LeadingMdTypeAndName $m.Groups[1].Value.Trim()
        if ($t -and $nm) { Add-MetadataPairToTable -Tbl $IntoTable -MdTag $t -ObjName $nm }
    }
    $qPrefixes = @($script:QueryRefPrefixToMdTag.Keys | ForEach-Object { [regex]::Escape($_) }) -join '|'
    if (-not [string]::IsNullOrWhiteSpace($qPrefixes)) {
        $rxQuery = [regex]("(?<![\w])($qPrefixes)\.([\wА-Яа-я]+)")
        foreach ($m in $rxQuery.Matches($Text)) {
            $qp = $m.Groups[1].Value
            $nm = $m.Groups[2].Value
            if ($script:QueryRefPrefixToMdTag.ContainsKey($qp)) {
                Add-MetadataPairToTable -Tbl $IntoTable -MdTag $script:QueryRefPrefixToMdTag[$qp] -ObjName $nm
            }
        }
    }
    # Элементы стиля типа «Цвет» в формах/макетах (не все ref="style:…" — иначе шрифты попадут в заглушку Color).
    foreach ($pat in @(
            '<BackColor>style:([^<]+)</BackColor>',
            '<TextColor>style:([^<]+)</TextColor>',
            '<TitleTextColor>style:([^<]+)</TitleTextColor>',
            '<BorderColor>style:([^<]+)</BorderColor>',
            '<LineColor>style:([^<]+)</LineColor>',
            '<HyperlinkColor>style:([^<]+)</HyperlinkColor>',
            'xsi:type="v8ui:Color">style:([^<]+)<'
        )) {
        foreach ($m in [regex]::Matches($Text, $pat)) {
            $nm = $m.Groups[1].Value.Trim()
            if ($nm -match '^[\wА-Яа-яЁё]+$') {
                if (Test-IsPlatformBuiltinStyleItemName -Name $nm) { continue }
                Add-MetadataPairToTable -Tbl $IntoTable -MdTag 'StyleItem' -ObjName $nm
            }
        }
    }
    foreach ($m in [regex]::Matches($Text, '<Item>\s*FunctionalOption\.([^<]+?)\s*</Item>')) {
        $nm = $m.Groups[1].Value.Trim()
        if ($nm -and ($nm -notmatch '\.')) {
            Add-MetadataPairToTable -Tbl $IntoTable -MdTag 'FunctionalOption' -ObjName $nm
        }
    }
    foreach ($m in [regex]::Matches($Text, '<Command>\s*(InformationRegister|AccumulationRegister|AccountingRegister|CalculationRegister)\.([^.]+)\.StandardCommand\.OpenByValue\.[^<]+\s*</Command>')) {
        $regTag = $m.Groups[1].Value
        $regName = $m.Groups[2].Value.Trim()
        if ($regName) {
            Add-MetadataPairToTable -Tbl $IntoTable -MdTag $regTag -ObjName $regName
        }
    }
    # Ссылки на объекты метаданных в элементах формы (кнопки, командная панель): CommonCommand.*, Document.*.StandardCommand.*, …
    # Не объекты КД: Form.Command.* (локальная команда формы), Form.StandardCommand.* (платформа), Form.Item.*.StandardCommand.*.
    foreach ($m in [regex]::Matches($Text, '<CommandName>\s*([^<]+?)\s*</CommandName>')) {
        $v = $m.Groups[1].Value.Trim()
        if ($v.Length -eq 0 -or $v -eq '0') { continue }
        if ($v.StartsWith('Form.Command.')) { continue }
        if ($v.StartsWith('Form.StandardCommand.')) { continue }
        if ($v.StartsWith('Form.Item.')) { continue }
        if ($v -match '^\d+(:[0-9a-fA-F-]+)?$') { continue }
        $t, $nm = Split-LeadingMdTypeAndName $v
        if ($t -and $nm) {
            Add-MetadataPairToTable -Tbl $IntoTable -MdTag $t -ObjName $nm
        }
    }
}

function Get-InitialFragmentXmlFiles {
    param([string]$DumpRootFull)
    $all = Get-ChildItem -LiteralPath $DumpRootFull -Recurse -Filter '*.xml' -File -ErrorAction Stop
    # ArrayList вместо List<T> — стабильнее в Windows PowerShell 5.1
    $list = [System.Collections.ArrayList]::new()
    foreach ($f in $all) {
        if ($f.Name -eq 'Configuration.xml' -and ($f.DirectoryName -eq $DumpRootFull)) { continue }
        $null = $list.Add($f)
    }
    return @($list.ToArray())
}

function Get-RequiredMetadataPairsFromXmlFiles {
    param([System.IO.FileInfo[]]$Files = @())
    $table = @{}
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    foreach ($f in $Files) {
        try {
            $txt = [System.IO.File]::ReadAllText($f.FullName, $utf8)
        }
        catch {
            continue
        }
        Expand-MetadataReferencesInText -Text $txt -IntoTable $table
    }
    return @($table.Keys)
}

function Get-MetaDataObjectFileHeader {
    $ver = if (-not [string]::IsNullOrWhiteSpace($script:DumpFormatVersion)) {
        $script:DumpFormatVersion
    } else {
        Get-ConfigDumpDefaultDumpFormatVersion
    }
    return @"
<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" xmlns:app="http://v8.1c.ru/8.2/managed-application/core" xmlns:cfg="http://v8.1c.ru/8.1/data/enterprise/current-config" xmlns:cmi="http://v8.1c.ru/8.2/managed-application/cmi" xmlns:ent="http://v8.1c.ru/8.1/data/enterprise" xmlns:lf="http://v8.1c.ru/8.2/managed-application/logform" xmlns:style="http://v8.1c.ru/8.1/data/ui/style" xmlns:sys="http://v8.1c.ru/8.1/data/ui/fonts/system" xmlns:v8="http://v8.1c.ru/8.1/data/core" xmlns:v8ui="http://v8.1c.ru/8.1/data/ui" xmlns:web="http://v8.1c.ru/8.1/data/ui/colors/web" xmlns:win="http://v8.1c.ru/8.1/data/ui/colors/windows" xmlns:xen="http://v8.1c.ru/8.3/xcf/enums" xmlns:xpr="http://v8.1c.ru/8.3/xcf/predef" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="$ver">
"@
}

function New-StubGuidList {
    param([int]$Count)
    $a = New-Object string[] $Count
    for ($i = 0; $i -lt $Count; $i++) {
        $a[$i] = [guid]::NewGuid().ToString()
    }
    return $a
}

function Rewrite-StubGuidsInMetadataFragment {
    param(
        [string]$Fragment,
        # Сохранить xr:TypeId/xr:ValueId (идентичность типов в ИБ при ссылках cfg:* на объекты основной конфигурации).
        [switch]$PreserveXrTypeAndValueIds
    )
    if ([string]::IsNullOrEmpty($Fragment)) { return $Fragment }
    $Fragment = [regex]::Replace($Fragment, 'uuid="[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"', {
            param($match)
            'uuid="' + [guid]::NewGuid().ToString() + '"'
        })
    if (-not $PreserveXrTypeAndValueIds) {
        $Fragment = [regex]::Replace($Fragment, '(?<=<xr:TypeId>)[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}(?=</xr:TypeId>)', {
                [guid]::NewGuid().ToString()
            })
        $Fragment = [regex]::Replace($Fragment, '(?<=<xr:ValueId>)[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}(?=</xr:ValueId>)', {
                [guid]::NewGuid().ToString()
            })
    }
    return $Fragment
}

# uuid корня (Document/Catalog/Enum/…) и InnerXml <InternalInfo> из одного эталонного файла — идентичность типов в сравнении/расширении.
function Get-MetaObjectReferenceIdentityFromMetaFile {
    param([Parameter(Mandatory)][string]$FilePath)
    $empty = [pscustomobject]@{
        Uuid                 = ''
        InternalInfoOuterXml = ''
    }
    if (-not (Test-Path -LiteralPath $FilePath)) { return $empty }
    try {
        [xml]$doc = New-Object System.Xml.XmlDocument
        $doc.PreserveWhitespace = $true
        $doc.Load($FilePath)
    }
    catch {
        return $empty
    }
    $nsMd = 'http://v8.1c.ru/8.3/MDClasses'
    $ns = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
    $ns.AddNamespace('m', $nsMd)
    $md = $doc.SelectSingleNode('/m:MetaDataObject', $ns)
    if ($null -eq $md) { return $empty }
    foreach ($ch in $md.ChildNodes) {
        if ($ch.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        $uu = $ch.GetAttribute('uuid')
        $iiNode = $ch.SelectSingleNode('./m:InternalInfo', $ns)
        $iiXml = if ($null -ne $iiNode) { $iiNode.OuterXml } else { '' }
        if ([string]::IsNullOrWhiteSpace($uu) -and [string]::IsNullOrWhiteSpace($iiXml)) { continue }
        return [pscustomobject]@{
            Uuid                 = if ($uu) { $uu.Trim() } else { '' }
            InternalInfoOuterXml = $iiXml
        }
    }
    return $empty
}

function Get-MetaObjectReferenceIdentityFromReferenceRoots {
    param(
        [Parameter(Mandatory)][string]$MdTag,
        [Parameter(Mandatory)][string]$ObjName,
        [string[]]$ReferenceRootCandidates = @()
    )
    $empty = [pscustomobject]@{
        Uuid                 = ''
        InternalInfoOuterXml = ''
    }
    if (-not $script:MdTypeToFolder.ContainsKey($MdTag)) { return $empty }
    $sub = $script:MdTypeToFolder[$MdTag]
    foreach ($rootRaw in $ReferenceRootCandidates) {
        if ([string]::IsNullOrWhiteSpace($rootRaw)) { continue }
        $root = [System.IO.Path]::GetFullPath($rootRaw.Trim())
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $fp = [System.IO.Path]::Combine($root, $sub, "$ObjName.xml")
        if (-not (Test-Path -LiteralPath $fp)) { continue }
        $id = Get-MetaObjectReferenceIdentityFromMetaFile -FilePath $fp
        if (-not [string]::IsNullOrWhiteSpace($id.InternalInfoOuterXml) -or -not [string]::IsNullOrWhiteSpace($id.Uuid)) {
            return $id
        }
    }
    return $empty
}

function Format-InternalInfoBlockForSyntheticObject {
    param(
        [Parameter(Mandatory)][string]$InternalInfoOuterXml,
        [Parameter(Mandatory)][string]$LineIndent
    )
    if ([string]::IsNullOrWhiteSpace($InternalInfoOuterXml)) { return '' }
    $sb = [System.Text.StringBuilder]::new()
    foreach ($line in ($InternalInfoOuterXml -split "`r?`n")) {
        $t = $line.TrimEnd()
        if ($t.Length -eq 0) { continue }
        $null = $sb.Append($LineIndent).Append($t.TrimStart()).Append("`r`n")
    }
    return $sb.ToString().TrimEnd([char]13, [char]10)
}

function Build-DependencyStubFragmentScanText {
    param([Parameter(Mandatory)][string]$DumpRootFull)
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $files = @(Get-ChildItem -LiteralPath $DumpRootFull -Recurse -Filter '*.xml' -File -ErrorAction SilentlyContinue)
    $sb = [System.Text.StringBuilder]::new()
    foreach ($f in $files) {
        if ($f.Name -eq 'Configuration.xml' -and $f.DirectoryName -eq $DumpRootFull) { continue }
        try {
            $null = $sb.AppendLine([System.IO.File]::ReadAllText($f.FullName, $utf8))
        }
        catch { }
    }
    return $sb.ToString()
}

# Один проход по XML: только файлы, ещё не учтённые в SeenPaths. Наращивает haystack, таблицу ссылок и Enum.*.EnumValue (без третьего полного чтения выгрузки после каскада).
function Add-IncomingXmlFilesToStubDependencyScanState {
    param(
        [Parameter(Mandatory)][string]$DumpRootFull,
        [Parameter(Mandatory)][System.Text.StringBuilder]$HaystackSb,
        [Parameter(Mandatory)][hashtable]$RefTable,
        [Parameter(Mandatory)][hashtable]$EnumToValuesAccum,
        # Первый раунд каскада: пустой HashSet — в PS 5.1 иначе «пустая коллекция» и отказ привязки.
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$SeenPaths,
        [Parameter(Mandatory)][string]$PythonExe,
        [Parameter(Mandatory)][string]$StubScanScriptPath
    )
    $seenTmp = [System.IO.Path]::GetTempFileName()
    $outTmp = [System.IO.Path]::GetTempFileName()
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    try {
        if ($SeenPaths.Count -gt 0) {
            $sbSeen = [System.Text.StringBuilder]::new()
            foreach ($s in $SeenPaths) {
                $null = $sbSeen.AppendLine($s)
            }
            [System.IO.File]::WriteAllText($seenTmp, $sbSeen.ToString(), $utf8NoBom)
        }
        else {
            [System.IO.File]::WriteAllText($seenTmp, '', $utf8NoBom)
        }
        $dumpArg = [System.IO.Path]::GetFullPath($DumpRootFull)
        $stubScanArgs = @(
            $StubScanScriptPath,
            '--dump-root', $dumpArg,
            '--seen-lines', $seenTmp,
            '--out-json', $outTmp
        )
        if (-not [string]::IsNullOrWhiteSpace($env:CONFIGDUMP_STUB_SCAN_EXECUTOR)) {
            $ex = $env:CONFIGDUMP_STUB_SCAN_EXECUTOR.Trim().ToLowerInvariant()
            if ($ex -eq 'processes' -or $ex -eq 'process') {
                $stubScanArgs += @('--executor', 'processes')
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($env:CONFIGDUMP_STUB_SCAN_WORKERS)) {
            $wn = 0
            if ([int]::TryParse($env:CONFIGDUMP_STUB_SCAN_WORKERS.Trim(), [ref]$wn) -and $wn -gt 0) {
                $stubScanArgs += @('--workers', ([string]$wn))
            }
        }
        & $PythonExe @stubScanArgs
        if ($LASTEXITCODE -ne 0) {
            throw "stub_dependency_scan.py завершился с кодом $LASTEXITCODE (сканирование XML для заглушек)."
        }
        $jsonText = [System.IO.File]::ReadAllText($outTmp, $utf8NoBom)
        $batch = $jsonText | ConvertFrom-Json
        if ($null -ne $batch.ref_keys) {
            foreach ($key in @($batch.ref_keys)) {
                if ([string]::IsNullOrWhiteSpace($key)) { continue }
                $RefTable[$key] = $true
            }
        }
        if ($null -ne $batch.enum_values) {
            foreach ($p in $batch.enum_values.PSObject.Properties) {
                $en = $p.Name
                $vals = $p.Value
                if ($null -eq $vals) { continue }
                foreach ($vn in @($vals)) {
                    if ([string]::IsNullOrWhiteSpace([string]$vn)) { continue }
                    if (-not $EnumToValuesAccum.ContainsKey($en)) {
                        $EnumToValuesAccum[$en] = @{}
                    }
                    $EnumToValuesAccum[$en][[string]$vn] = $true
                }
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($batch.haystack_append)) {
            $null = $HaystackSb.Append([string]$batch.haystack_append)
        }
        if ($null -ne $batch.new_seen) {
            foreach ($fp in @($batch.new_seen)) {
                if ([string]::IsNullOrWhiteSpace($fp)) { continue }
                $null = $SeenPaths.Add([string]$fp)
            }
        }
    }
    finally {
        Remove-Item -LiteralPath $seenTmp -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $outTmp -Force -ErrorAction SilentlyContinue
    }
}

# Один проход по списку файлов: предопределённые EnumValue + таблица ссылок (вместо двух полных чтений).
function Get-EnumPredefinedAndMetadataRefTableFromFragmentFiles {
    param([System.IO.FileInfo[]]$Files = @())
    $dict = @{}
    $table = @{}
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $rx = [regex]'Enum\.(\w+)\.EnumValue\.(\w+)'
    foreach ($f in $Files) {
        try {
            $txt = [System.IO.File]::ReadAllText($f.FullName, $utf8)
        }
        catch {
            continue
        }
        foreach ($m in $rx.Matches($txt)) {
            $en = $m.Groups[1].Value
            $vn = $m.Groups[2].Value
            if (-not $dict.ContainsKey($en)) {
                $dict[$en] = @{}
            }
            $dict[$en][$vn] = $true
        }
        Expand-MetadataReferencesInText -Text $txt -IntoTable $table
    }
    return [pscustomobject]@{
        EnumToValues      = $dict
        MetadataRefTable  = $table
    }
}

function Get-DependencyStubTypeCreationRank {
    param([string]$MdTag)
    switch ($MdTag) {
        'Enum' { return 10 }
        'DefinedType' { return 15 }
        'Constant' { return 20 }
        'SessionParameter' { return 30 }
        'FunctionalOptionsParameter' { return 35 }
        'FunctionalOption' { return 40 }
        'CommonModule' { return 45 }
        'StyleItem' { return 48 }
        'Catalog' { return 200 }
        'Document' { return 300 }
        default {
            if ($MdTag -match 'Register$|ChartOf|Accumulation|InformationRegister|AccountingRegister|CalculationRegister') {
                return 250
            }
            return 100
        }
    }
}

function Get-DocumentRelatedFragmentScanText {
    param(
        [Parameter(Mandatory)][string]$DumpRootFull,
        [Parameter(Mandatory)][string]$DocName
    )
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $sb = [System.Text.StringBuilder]::new()
    $paths = @(
        [System.IO.Path]::Combine($DumpRootFull, 'Documents', "$DocName.xml"),
        [System.IO.Path]::Combine($DumpRootFull, 'Documents', $DocName)
    )
    foreach ($p in $paths) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        if ((Get-Item -LiteralPath $p) -is [System.IO.DirectoryInfo]) {
            foreach ($fx in @(Get-ChildItem -LiteralPath $p -Recurse -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
                try {
                    $null = $sb.AppendLine([System.IO.File]::ReadAllText($fx.FullName, $utf8))
                }
                catch { }
            }
        }
        else {
            try {
                $null = $sb.AppendLine([System.IO.File]::ReadAllText($p, $utf8))
            }
            catch { }
        }
    }
    return $sb.ToString()
}

function Get-DataPathLikeStringsFromText {
    param([Parameter(Mandatory)][string]$Text)
    if ($null -ne $script:StubDataPathMruText -and $script:StubDataPathMruText -ceq $Text -and $null -ne $script:StubDataPathMruSet) {
        return $script:StubDataPathMruSet
    }
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($pat in @(
            '<DataPath[^>]*>([^<]+)</DataPath>',
            '<xr:DataPath[^>]*>([^<]+)</xr:DataPath>'
        )) {
        foreach ($m in [regex]::Matches($Text, $pat)) {
            $s = $m.Groups[1].Value.Trim()
            if ($s.Length -gt 0) { [void]$set.Add($s) }
        }
    }
    $script:StubDataPathMruText = $Text
    $script:StubDataPathMruSet = $set
    return $set
}

function Get-CatalogAttributeNamesFromFragmentScan {
    param(
        [Parameter(Mandatory)][string]$Haystack,
        [Parameter(Mandatory)][string]$CatalogName
    )
    $names = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($path in (Get-DataPathLikeStringsFromText -Text $Haystack)) {
        $segs = @($path -split '\.')
        for ($i = 0; $i -lt $segs.Count - 1; $i++) {
            if ($segs[$i] -eq $CatalogName) {
                $next = $segs[$i + 1]
                if ($next -and $next -notmatch '^(StandardAttribute|TabularSection|Attribute)$') {
                    [void]$names.Add($next)
                }
            }
        }
    }
    # Запятая: не разворачивать HashSet в поток вывода (0 элементов → $null, 1 → string без .Count в StrictMode).
    return ,$names
}

function Get-DynamicListMainTableBindingsFromHaystack {
    param([Parameter(Mandatory)][string]$Haystack)
    $bindings = [System.Collections.Generic.List[object]]::new()
    foreach ($m in [regex]::Matches($Haystack, '(?is)<Attribute\s+name="([^"]+)"[^>]*>.*?<Settings[^>]*xsi:type\s*=\s*"DynamicList"[^>]*>.*?<MainTable>\s*([^<]+?)\s*</MainTable>')) {
        $listName = $m.Groups[1].Value
        $mainTable = $m.Groups[2].Value.Trim()
        $t, $nm = Split-LeadingMdTypeAndName $mainTable
        if ($t -and $nm) {
            $bindings.Add([pscustomobject]@{
                    ListName = $listName
                    MdTag    = $t
                    ObjName  = $nm
                })
        }
    }
    return @($bindings.ToArray())
}

function Add-CatalogAttributeNeedsFromDynamicListDataPaths {
    param(
        [Parameter(Mandatory)][string]$Haystack,
        [Parameter(Mandatory)][hashtable]$PerCatalog
    )
    foreach ($b in (Get-DynamicListMainTableBindingsFromHaystack -Haystack $Haystack)) {
        if ($null -eq $b) { continue }
        if ($b.MdTag -cne 'Catalog') { continue }
        $cat = [string]$b.ObjName
        $listName = [string]$b.ListName
        foreach ($path in (Get-DataPathLikeStringsFromText -Text $Haystack)) {
            if (-not $path.StartsWith("${listName}.")) { continue }
            $rest = $path.Substring($listName.Length + 1)
            if ([string]::IsNullOrWhiteSpace($rest)) { continue }
            $attrName = ($rest -split '\.', 2)[0]
            if ($attrName -match '^(DefaultPicture)$') { continue }
            if (-not $PerCatalog.ContainsKey($cat)) {
                $PerCatalog[$cat] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            }
            [void]$PerCatalog[$cat].Add($attrName)
        }
    }
}

function Add-DocumentTabularSectionColumnCatalogRefsToMap {
    param(
        [Parameter(Mandatory)][string]$DocXmlPath,
        [Parameter(Mandatory)][hashtable]$Map
    )
    if (-not (Test-Path -LiteralPath $DocXmlPath)) { return }
    try {
        [xml]$x = New-Object System.Xml.XmlDocument
        $x.PreserveWhitespace = $true
        $x.Load($DocXmlPath)
    }
    catch {
        return
    }
    $nsMd = 'http://v8.1c.ru/8.3/MDClasses'
    $ns = New-Object System.Xml.XmlNamespaceManager($x.NameTable)
    $ns.AddNamespace('m', $nsMd)
    $ns.AddNamespace('v8', 'http://v8.1c.ru/8.1/data/core')
    $coDoc = $x.SelectSingleNode('/m:MetaDataObject/m:Document/m:ChildObjects', $ns)
    if ($null -eq $coDoc) {
        return
    }
    foreach ($tsNode in $coDoc.ChildNodes) {
        if ($tsNode.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        if ($tsNode.LocalName -ne 'TabularSection') { continue }
        $tsTableName = Get-MetadataObjectPropertiesName -Element $tsNode -Ns $ns
        if ([string]::IsNullOrWhiteSpace($tsTableName)) { continue }
        $tsCo = $tsNode.SelectSingleNode('./m:ChildObjects', $ns)
        if ($null -eq $tsCo) { continue }
        foreach ($attr in @($tsCo.SelectNodes('./m:Attribute', $ns))) {
            $colName = Get-MetadataObjectPropertiesName -Element $attr -Ns $ns
            if ([string]::IsNullOrWhiteSpace($colName)) { continue }
            foreach ($typeNd in @($attr.SelectNodes('./m:Properties/m:Type/v8:Type', $ns))) {
                $txt = $typeNd.InnerText.Trim()
                if ($txt -match '^cfg:CatalogRef\.(.+)$') {
                    $key = "${tsTableName}|${colName}"
                    $Map[$key] = $Matches[1]
                }
            }
        }
    }
}

function Build-TabularSectionColumnCatalogRefMap {
    param(
        [string]$DumpRootFull = '',
        [string]$ReferenceRootFull = '',
        [string]$MainConfigurationRootFull = ''
    )
    $cacheKey = "${DumpRootFull}|${ReferenceRootFull}|${MainConfigurationRootFull}"
    if ($null -ne $script:StubTsColMapKey -and $script:StubTsColMapKey -ceq $cacheKey -and $null -ne $script:StubTsColMapValue) {
        return $script:StubTsColMapValue
    }
    $map = @{}
    $docDirs = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($DumpRootFull)) {
        $d = [System.IO.Path]::Combine($DumpRootFull, 'Documents')
        if (Test-Path -LiteralPath $d) { $docDirs.Add($d) }
    }
    if (-not [string]::IsNullOrWhiteSpace($ReferenceRootFull)) {
        $d = [System.IO.Path]::Combine($ReferenceRootFull, 'Documents')
        if (Test-Path -LiteralPath $d) { $docDirs.Add($d) }
    }
    if (-not [string]::IsNullOrWhiteSpace($MainConfigurationRootFull)) {
        $d = [System.IO.Path]::Combine($MainConfigurationRootFull, 'Documents')
        if (Test-Path -LiteralPath $d) { $docDirs.Add($d) }
    }
    foreach ($docDir in $docDirs) {
        foreach ($fx in @(Get-ChildItem -LiteralPath $docDir -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
            Add-DocumentTabularSectionColumnCatalogRefsToMap -DocXmlPath $fx.FullName -Map $map
        }
    }
    $script:StubTsColMapKey = $cacheKey
    $script:StubTsColMapValue = $map
    return $map
}

function Try-GetCatalogAttributeSingleCatalogRef {
    param(
        [Parameter(Mandatory)][string]$CatalogName,
        [Parameter(Mandatory)][string]$AttributeName,
        [string]$DumpRootFull = '',
        [string]$ReferenceRootFull = '',
        [string]$MainConfigurationRootFull = ''
    )
    foreach ($root in @($DumpRootFull, $ReferenceRootFull, $MainConfigurationRootFull)) {
        if ([string]::IsNullOrWhiteSpace($root)) { continue }
        $p = [System.IO.Path]::Combine($root, 'Catalogs', "$CatalogName.xml")
        if (-not (Test-Path -LiteralPath $p)) { continue }
        try {
            [xml]$x = New-Object System.Xml.XmlDocument
            $x.PreserveWhitespace = $true
            $x.Load($p)
        }
        catch {
            continue
        }
        $nsMd = 'http://v8.1c.ru/8.3/MDClasses'
        $ns = New-Object System.Xml.XmlNamespaceManager($x.NameTable)
        $ns.AddNamespace('m', $nsMd)
        $ns.AddNamespace('v8', 'http://v8.1c.ru/8.1/data/core')
        $co = $x.SelectSingleNode('/m:MetaDataObject/m:Catalog/m:ChildObjects', $ns)
        if ($null -eq $co) { continue }
        foreach ($attr in @($co.SelectNodes('./m:Attribute', $ns))) {
            $an = Get-MetadataObjectPropertiesName -Element $attr -Ns $ns
            if ($an -cne $AttributeName) { continue }
            foreach ($typeNd in @($attr.SelectNodes('./m:Properties/m:Type/v8:Type', $ns))) {
                $txt = $typeNd.InnerText.Trim()
                if ($txt -match '^cfg:CatalogRef\.(.+)$') {
                    return $Matches[1]
                }
            }
        }
    }
    return $null
}

function Add-CatalogAttributeNeedsFromTabularSectionDataPaths {
    param(
        [Parameter(Mandatory)][string]$Haystack,
        [string]$DumpRootFull = '',
        [string]$ReferenceRootFull = '',
        [string]$MainConfigurationRootFull = '',
        [Parameter(Mandatory)][hashtable]$PerCatalog
    )
    if ([string]::IsNullOrWhiteSpace($DumpRootFull) -and [string]::IsNullOrWhiteSpace($ReferenceRootFull) -and [string]::IsNullOrWhiteSpace($MainConfigurationRootFull)) {
        return
    }
    $tsColMap = Build-TabularSectionColumnCatalogRefMap -DumpRootFull $DumpRootFull -ReferenceRootFull $ReferenceRootFull -MainConfigurationRootFull $MainConfigurationRootFull
    if ($null -eq $tsColMap -or $tsColMap.Count -eq 0) {
        return
    }
    $anchors = @('Объект', 'Object', 'Запись', 'Record')
    foreach ($path in (Get-DataPathLikeStringsFromText -Text $Haystack)) {
        $segs = @($path -split '\.')
        if ($segs.Count -lt 4) { continue }
        if ($anchors -notcontains $segs[0]) { continue }
        $tsName = $segs[1]
        $colName = $segs[2]
        $mapKey = "${tsName}|${colName}"
        if (-not $tsColMap.ContainsKey($mapKey)) { continue }
        $cat = [string]$tsColMap[$mapKey]
        $idx = 3
        while ($idx -lt $segs.Count) {
            $attrName = $segs[$idx]
            if (-not $PerCatalog.ContainsKey($cat)) {
                $PerCatalog[$cat] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            }
            [void]$PerCatalog[$cat].Add($attrName)
            $idx++
            if ($idx -ge $segs.Count) { break }
            $nextCat = Try-GetCatalogAttributeSingleCatalogRef -CatalogName $cat -AttributeName $attrName -DumpRootFull $DumpRootFull -ReferenceRootFull $ReferenceRootFull -MainConfigurationRootFull $MainConfigurationRootFull
            if ([string]::IsNullOrWhiteSpace($nextCat)) { break }
            $cat = $nextCat
        }
    }
}

function Get-DocumentTabularSectionNamesFromFragmentScan {
    param([Parameter(Mandatory)][string]$Haystack)
    $names = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $anchors = @('Объект', 'Object', 'Запись', 'Record')
    foreach ($path in (Get-DataPathLikeStringsFromText -Text $Haystack)) {
        $segs = @($path -split '\.')
        if ($segs.Count -lt 3) { continue }
        if ($anchors -contains $segs[0]) {
            [void]$names.Add($segs[1])
        }
    }
    return ,$names
}

function Get-TabularSectionAttributeNamesFromFragmentScan {
    param(
        [Parameter(Mandatory)][string]$Haystack,
        [Parameter(Mandatory)][string]$TsName
    )
    $names = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $anchors = @('Объект', 'Object', 'Запись', 'Record')
    foreach ($path in (Get-DataPathLikeStringsFromText -Text $Haystack)) {
        $segs = @($path -split '\.')
        if ($segs.Count -lt 3) { continue }
        if ($anchors -contains $segs[0] -and $segs[1] -eq $TsName) {
            [void]$names.Add($segs[2])
        }
    }
    return ,$names
}

function Test-TabularSectionMentionedWithoutColumns {
    param(
        [Parameter(Mandatory)][string]$Haystack,
        [Parameter(Mandatory)][string]$TsName
    )
    $anchors = @('Объект', 'Object', 'Запись', 'Record')
    foreach ($path in (Get-DataPathLikeStringsFromText -Text $Haystack)) {
        $segs = @($path -split '\.')
        if ($segs.Count -eq 2 -and $anchors -contains $segs[0] -and $segs[1] -eq $TsName) {
            return $true
        }
    }
    return $false
}

function Minimize-StubMetadataAttributeOuterXml {
    param(
        [Parameter(Mandatory)][string]$OuterXml,
        [Parameter(Mandatory)][string]$DumpRootFull
    )
    $x = [regex]::Replace($OuterXml, '(?s)<QueryText>.*?</QueryText>', '')
    $typeBlockRx = [regex]'(?s)(<Type>)(.*?)(</Type>)'
    $mType = $typeBlockRx.Match($x)
    if (-not $mType.Success) {
        return $x
    }
    $inner = $mType.Groups[2].Value
    $needString = $false
    foreach ($m in [regex]::Matches($inner, 'cfg:(\w+)\.(\w+)')) {
        $tag = Resolve-CfgRefPrefixToMdTag -Prefix $m.Groups[1].Value
        $nm = $m.Groups[2].Value
        if (-not $tag -or -not (Test-MetadataObjectPresentInDump -DumpRootFull $DumpRootFull -MdTag $tag -ObjName $nm)) {
            $needString = $true
            break
        }
    }
    if ($needString) {
        $replacement = @"
			<Type>
				<v8:Type>xs:string</v8:Type>
				<v8:StringQualifiers>
					<v8:Length>500</v8:Length>
					<v8:AllowedLength>Variable</v8:AllowedLength>
				</v8:StringQualifiers>
			</Type>
"@
        $x = $typeBlockRx.Replace($x, $replacement, 1)
    }
    return $x
}

function Get-MetadataObjectPropertiesName {
    param(
        [System.Xml.XmlElement]$Element,
        [System.Xml.XmlNamespaceManager]$Ns
    )
    $nameNd = $Element.SelectSingleNode('./m:Properties/m:Name', $Ns)
    if ($null -eq $nameNd) { return '' }
    return $nameNd.InnerText.Trim()
}

function Append-IndentedMetadataInnerXml {
    param(
        [System.Text.StringBuilder]$Sb,
        [Parameter(Mandatory)][string]$Fragment
    )
    $raw = Rewrite-StubGuidsInMetadataFragment -Fragment $Fragment -PreserveXrTypeAndValueIds
    foreach ($line in ($raw -split "`r?`n")) {
        $trim = $line.TrimStart()
        if ($trim.Length -eq 0) { continue }
        $null = $Sb.Append("`r`n`t`t`t")
        $null = $Sb.Append($trim)
    }
}

function Get-TabularSectionsInnerXmlFromReferenceDocument {
    param(
        [Parameter(Mandatory)][string]$ReferenceRootFull,
        [Parameter(Mandatory)][string]$ObjName,
        [string]$DumpRootFull = ''
    )
    if ([string]::IsNullOrWhiteSpace($DumpRootFull)) {
        return ''
    }
    $haystack = Get-DocumentRelatedFragmentScanText -DumpRootFull $DumpRootFull -DocName $ObjName
    if ([string]::IsNullOrWhiteSpace($haystack)) {
        return ''
    }
    $tsNeeded = Get-DocumentTabularSectionNamesFromFragmentScan -Haystack $haystack
    if ($tsNeeded.Count -eq 0) {
        return ''
    }
    $refDoc = [System.IO.Path]::Combine($ReferenceRootFull, 'Documents', "$ObjName.xml")
    if (-not (Test-Path -LiteralPath $refDoc)) {
        return ''
    }
    try {
        [xml]$x = New-Object System.Xml.XmlDocument
        $x.PreserveWhitespace = $true
        $x.Load($refDoc)
    }
    catch {
        Write-Warning "Не удалось прочитать эталон документа для ТЧ: $refDoc — $($_.Exception.Message)"
        return ''
    }
    $nsMd = 'http://v8.1c.ru/8.3/MDClasses'
    $ns = New-Object System.Xml.XmlNamespaceManager($x.NameTable)
    $ns.AddNamespace('m', $nsMd)
    $co = $x.SelectSingleNode('/m:MetaDataObject/m:Document/m:ChildObjects', $ns)
    if ($null -eq $co) {
        return ''
    }
    $sb = [System.Text.StringBuilder]::new()
    foreach ($tsNode in $co.ChildNodes) {
        if ($tsNode.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        if ($tsNode.LocalName -ne 'TabularSection') { continue }
        $tsTableName = Get-MetadataObjectPropertiesName -Element $tsNode -Ns $ns
        if ([string]::IsNullOrWhiteSpace($tsTableName) -or -not $tsNeeded.Contains($tsTableName)) {
            continue
        }
        $allowedAttr = Get-TabularSectionAttributeNamesFromFragmentScan -Haystack $haystack -TsName $tsTableName
        $useAllAttrs = ($allowedAttr.Count -eq 0) -or (Test-TabularSectionMentionedWithoutColumns -Haystack $haystack -TsName $tsTableName)
        $tsClone = $tsNode.CloneNode($true)
        $tsCo = $tsClone.SelectSingleNode('./m:ChildObjects', $ns)
        if ($null -ne $tsCo) {
            $toRemove = [System.Collections.Generic.List[System.Xml.XmlNode]]::new()
            foreach ($ch in @($tsCo.SelectNodes('./m:Attribute', $ns))) {
                if ($useAllAttrs) { continue }
                $an = Get-MetadataObjectPropertiesName -Element $ch -Ns $ns
                if (-not $allowedAttr.Contains($an)) {
                    $toRemove.Add($ch) | Out-Null
                }
            }
            foreach ($r in $toRemove) {
                $null = $tsCo.RemoveChild($r)
            }
            foreach ($attr in @($tsCo.SelectNodes('./m:Attribute', $ns))) {
                $min = Minimize-StubMetadataAttributeOuterXml -OuterXml $attr.OuterXml -DumpRootFull $DumpRootFull
                $docAttr = New-Object System.Xml.XmlDocument
                $docAttr.PreserveWhitespace = $true
                try {
                    $docAttr.LoadXml($min)
                }
                catch {
                    continue
                }
                $imported = $tsClone.OwnerDocument.ImportNode($docAttr.DocumentElement, $true)
                $null = $tsCo.ReplaceChild($imported, $attr)
            }
        }
        Append-IndentedMetadataInnerXml -Sb $sb -Fragment $tsClone.OuterXml
    }
    return $sb.ToString()
}

function Test-IsPlatformBuiltinStyleItemName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    # Предопределённые элементы темы платформы — нельзя объявлять в метаданных конфигурации (ошибка «Недопустимое имя»).
    if ($script:PlatformBuiltinStyleItemNames.ContainsKey($Name)) {
        return $true
    }
    return $false
}

function Get-ReferenceCatalogChildObjectsInnerXml {
    param(
        [Parameter(Mandatory)][string]$ReferenceRootFull,
        [Parameter(Mandatory)][string]$ObjName,
        [string]$DumpRootFull = '',
        [string]$MainConfigurationReferenceRootFull = ''
    )
    $haystack = $script:DependencyStubFragmentScanText
    if ([string]::IsNullOrWhiteSpace($haystack)) {
        $haystack = Build-DependencyStubFragmentScanText -DumpRootFull $DumpRootFull
    }
    $needed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($pack in @(Get-CatalogAttributeNamesFromFragmentScan -Haystack $haystack -CatalogName $ObjName)) {
        if ($null -eq $pack) { continue }
        foreach ($one in $pack) {
            if ($null -ne $one -and -not [string]::IsNullOrWhiteSpace([string]$one)) {
                [void]$needed.Add([string]$one)
            }
        }
    }
    $fromTsColPaths = @{}
    Add-CatalogAttributeNeedsFromTabularSectionDataPaths -Haystack $haystack -DumpRootFull $DumpRootFull -ReferenceRootFull $ReferenceRootFull -MainConfigurationRootFull $MainConfigurationReferenceRootFull -PerCatalog $fromTsColPaths
    Add-CatalogAttributeNeedsFromDynamicListDataPaths -Haystack $haystack -PerCatalog $fromTsColPaths
    if ($fromTsColPaths.ContainsKey($ObjName)) {
        foreach ($one in $fromTsColPaths[$ObjName]) {
            [void]$needed.Add($one)
        }
    }
    if ($needed.Count -eq 0) {
        return ''
    }
    $refCat = $null
    foreach ($rootCand in @($ReferenceRootFull, $MainConfigurationReferenceRootFull)) {
        if ([string]::IsNullOrWhiteSpace($rootCand)) { continue }
        $candPath = [System.IO.Path]::Combine([System.IO.Path]::GetFullPath($rootCand), 'Catalogs', "$ObjName.xml")
        if (Test-Path -LiteralPath $candPath) {
            $refCat = $candPath
            break
        }
    }
    if ($null -eq $refCat) {
        return ''
    }
    try {
        [xml]$x = New-Object System.Xml.XmlDocument
        $x.PreserveWhitespace = $true
        $x.Load($refCat)
    }
    catch {
        Write-Warning "Не удалось прочитать эталон справочника для реквизитов: $refCat — $($_.Exception.Message)"
        return ''
    }
    $nsMd = 'http://v8.1c.ru/8.3/MDClasses'
    $ns = New-Object System.Xml.XmlNamespaceManager($x.NameTable)
    $ns.AddNamespace('m', $nsMd)
    $co = $x.SelectSingleNode('/m:MetaDataObject/m:Catalog/m:ChildObjects', $ns)
    if ($null -eq $co) {
        return ''
    }
    $sb = [System.Text.StringBuilder]::new()
    foreach ($ch in $co.ChildNodes) {
        if ($ch.NodeType -ne [System.Xml.XmlNodeType]::Element) {
            continue
        }
        if ($ch.LocalName -ne 'Attribute') {
            continue
        }
        $an = Get-MetadataObjectPropertiesName -Element $ch -Ns $ns
        if (-not $needed.Contains($an)) {
            continue
        }
        $min = Minimize-StubMetadataAttributeOuterXml -OuterXml $ch.OuterXml -DumpRootFull $DumpRootFull
        Append-IndentedMetadataInnerXml -Sb $sb -Fragment $min
    }
    return $sb.ToString()
}

function Get-SyntheticDocumentMetadataXml {
    param(
        [string]$ObjName,
        [string]$ReferenceConfigurationRoot = '',
        [string]$MainConfigurationReferenceRoot = '',
        [string]$DumpRootFull = ''
    )
    $e = [System.Security.SecurityElement]::Escape($ObjName)
    $g = New-StubGuidList 11
    $hdr = Get-MetaDataObjectFileHeader
    # Сначала полный эталон (-ReferenceConfigurationRoot): во фрагменте основной КФ файл объекта может быть заглушкой с чужими TypeId.
    $refId = Get-MetaObjectReferenceIdentityFromReferenceRoots -MdTag 'Document' -ObjName $ObjName -ReferenceRootCandidates @(
        $ReferenceConfigurationRoot,
        $MainConfigurationReferenceRoot
    )
    $docUuid = if (-not [string]::IsNullOrWhiteSpace($refId.Uuid)) { $refId.Uuid } else { $g[0] }
    if (-not [string]::IsNullOrWhiteSpace($refId.InternalInfoOuterXml)) {
        $docInternalBlock = (Format-InternalInfoBlockForSyntheticObject -InternalInfoOuterXml $refId.InternalInfoOuterXml -LineIndent "`t`t")
    }
    else {
        $docInternalBlock = @"
		<InternalInfo>
			<xr:GeneratedType name="DocumentObject.$e" category="Object">
				<xr:TypeId>$($g[1])</xr:TypeId>
				<xr:ValueId>$($g[2])</xr:ValueId>
			</xr:GeneratedType>
			<xr:GeneratedType name="DocumentRef.$e" category="Ref">
				<xr:TypeId>$($g[3])</xr:TypeId>
				<xr:ValueId>$($g[4])</xr:ValueId>
			</xr:GeneratedType>
			<xr:GeneratedType name="DocumentSelection.$e" category="Selection">
				<xr:TypeId>$($g[5])</xr:TypeId>
				<xr:ValueId>$($g[6])</xr:ValueId>
			</xr:GeneratedType>
			<xr:GeneratedType name="DocumentList.$e" category="List">
				<xr:TypeId>$($g[7])</xr:TypeId>
				<xr:ValueId>$($g[8])</xr:ValueId>
			</xr:GeneratedType>
			<xr:GeneratedType name="DocumentManager.$e" category="Manager">
				<xr:TypeId>$($g[9])</xr:TypeId>
				<xr:ValueId>$($g[10])</xr:ValueId>
			</xr:GeneratedType>
		</InternalInfo>
"@
    }
    $docStd = @'
			<StandardAttributes>
				<xr:StandardAttribute name="Posted">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="Ref">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="DeletionMark">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="Date">
					<xr:LinkByType/>
					<xr:FillChecking>ShowError</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="Number">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
			</StandardAttributes>
'@
    return @"
$hdr
	<Document uuid="$docUuid">
$docInternalBlock
		<Properties>
			<Name>$e</Name>
			<Synonym>
				<v8:item>
					<v8:lang>ru</v8:lang>
					<v8:content>$e</v8:content>
				</v8:item>
			</Synonym>
			<Comment/>
			<UseStandardCommands>true</UseStandardCommands>
			<Numerator/>
			<NumberType>String</NumberType>
			<NumberLength>11</NumberLength>
			<NumberAllowedLength>Fixed</NumberAllowedLength>
			<NumberPeriodicity>Year</NumberPeriodicity>
			<CheckUnique>true</CheckUnique>
			<Autonumbering>true</Autonumbering>
$docStd
			<Characteristics/>
			<BasedOn/>
			<InputByString>
				<xr:Field>Document.$e.StandardAttribute.Number</xr:Field>
			</InputByString>
			<CreateOnInput>Use</CreateOnInput>
			<SearchStringModeOnInputByString>Begin</SearchStringModeOnInputByString>
			<FullTextSearchOnInputByString>DontUse</FullTextSearchOnInputByString>
			<ChoiceDataGetModeOnInputByString>Directly</ChoiceDataGetModeOnInputByString>
			<DefaultObjectForm/>
			<DefaultListForm/>
			<DefaultChoiceForm/>
			<AuxiliaryObjectForm/>
			<AuxiliaryListForm/>
			<AuxiliaryChoiceForm/>
			<Posting>Deny</Posting>
			<RealTimePosting>Deny</RealTimePosting>
			<RegisterRecordsDeletion>AutoDeleteOff</RegisterRecordsDeletion>
			<RegisterRecordsWritingOnPost>WriteSelected</RegisterRecordsWritingOnPost>
			<SequenceFilling>AutoFillOff</SequenceFilling>
			<RegisterRecords/>
			<PostInPrivilegedMode>true</PostInPrivilegedMode>
			<UnpostInPrivilegedMode>true</UnpostInPrivilegedMode>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<DataLockFields/>
			<DataLockControlMode>Automatic</DataLockControlMode>
			<FullTextSearch>Use</FullTextSearch>
			<ObjectPresentation/>
			<ExtendedObjectPresentation/>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
			<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
			<DataHistory>DontUse</DataHistory>
			<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>
			<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>
		</Properties>
$(
    $tsInner = ''
    foreach ($rootCand in @($MainConfigurationReferenceRoot, $ReferenceConfigurationRoot)) {
        if ([string]::IsNullOrWhiteSpace($rootCand)) { continue }
        $refFull = [System.IO.Path]::GetFullPath($rootCand.Trim())
        if (-not (Test-Path -LiteralPath $refFull)) { continue }
        $tsInner = Get-TabularSectionsInnerXmlFromReferenceDocument -ReferenceRootFull $refFull -ObjName $ObjName -DumpRootFull $DumpRootFull
        if (-not [string]::IsNullOrEmpty($tsInner)) { break }
    }
    if ([string]::IsNullOrEmpty($tsInner)) {
        "`t`t<ChildObjects/>"
    }
    else {
        "`t`t<ChildObjects>$tsInner`r`n`t`t</ChildObjects>"
    }
)
	</Document>
</MetaDataObject>
"@
}

function Get-SyntheticCatalogMetadataXml {
    param(
        [string]$ObjName,
        [string]$ReferenceConfigurationRoot = '',
        [string]$MainConfigurationReferenceRoot = '',
        [string]$DumpRootFull = ''
    )
    $e = [System.Security.SecurityElement]::Escape($ObjName)
    $g = New-StubGuidList 11
    $hdr = Get-MetaDataObjectFileHeader
    $refCatId = Get-MetaObjectReferenceIdentityFromReferenceRoots -MdTag 'Catalog' -ObjName $ObjName -ReferenceRootCandidates @(
        $ReferenceConfigurationRoot,
        $MainConfigurationReferenceRoot
    )
    $catUuid = if (-not [string]::IsNullOrWhiteSpace($refCatId.Uuid)) { $refCatId.Uuid } else { $g[0] }
    if (-not [string]::IsNullOrWhiteSpace($refCatId.InternalInfoOuterXml)) {
        $catInternalBlock = (Format-InternalInfoBlockForSyntheticObject -InternalInfoOuterXml $refCatId.InternalInfoOuterXml -LineIndent "`t`t")
    }
    else {
        $catInternalBlock = @"
		<InternalInfo>
			<xr:GeneratedType name="CatalogObject.$e" category="Object">
				<xr:TypeId>$($g[1])</xr:TypeId>
				<xr:ValueId>$($g[2])</xr:ValueId>
			</xr:GeneratedType>
			<xr:GeneratedType name="CatalogRef.$e" category="Ref">
				<xr:TypeId>$($g[3])</xr:TypeId>
				<xr:ValueId>$($g[4])</xr:ValueId>
			</xr:GeneratedType>
			<xr:GeneratedType name="CatalogSelection.$e" category="Selection">
				<xr:TypeId>$($g[5])</xr:TypeId>
				<xr:ValueId>$($g[6])</xr:ValueId>
			</xr:GeneratedType>
			<xr:GeneratedType name="CatalogList.$e" category="List">
				<xr:TypeId>$($g[7])</xr:TypeId>
				<xr:ValueId>$($g[8])</xr:ValueId>
			</xr:GeneratedType>
			<xr:GeneratedType name="CatalogManager.$e" category="Manager">
				<xr:TypeId>$($g[9])</xr:TypeId>
				<xr:ValueId>$($g[10])</xr:ValueId>
			</xr:GeneratedType>
		</InternalInfo>
"@
    }
    $catStd = @'
			<StandardAttributes>
				<xr:StandardAttribute name="PredefinedDataName">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="Predefined">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="Ref">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="DeletionMark">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="IsFolder">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="Owner">
					<xr:LinkByType/>
					<xr:FillChecking>ShowError</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>true</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>Deny</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="Parent">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>true</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="Description">
					<xr:LinkByType/>
					<xr:FillChecking>ShowError</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="Code">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:type="xs:string">         </xr:FillValue>
					<xr:Mask>999999999</xr:Mask>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
			</StandardAttributes>
'@
    return @"
$hdr
	<Catalog uuid="$catUuid">
$catInternalBlock
		<Properties>
			<Name>$e</Name>
			<Synonym>
				<v8:item>
					<v8:lang>ru</v8:lang>
					<v8:content>$e</v8:content>
				</v8:item>
			</Synonym>
			<Comment/>
			<Hierarchical>false</Hierarchical>
			<HierarchyType>HierarchyFoldersAndItems</HierarchyType>
			<LimitLevelCount>false</LimitLevelCount>
			<LevelCount>2</LevelCount>
			<FoldersOnTop>true</FoldersOnTop>
			<UseStandardCommands>true</UseStandardCommands>
			<Owners/>
			<SubordinationUse>ToItems</SubordinationUse>
			<CodeLength>9</CodeLength>
			<DescriptionLength>50</DescriptionLength>
			<CodeType>String</CodeType>
			<CodeAllowedLength>Fixed</CodeAllowedLength>
			<CodeSeries>WholeCatalog</CodeSeries>
			<CheckUnique>true</CheckUnique>
			<Autonumbering>true</Autonumbering>
			<DefaultPresentation>AsDescription</DefaultPresentation>
$catStd
			<Characteristics/>
			<PredefinedDataUpdate>Auto</PredefinedDataUpdate>
			<EditType>InList</EditType>
			<QuickChoice>false</QuickChoice>
			<ChoiceMode>BothWays</ChoiceMode>
			<InputByString>
				<xr:Field>Catalog.$e.StandardAttribute.Description</xr:Field>
			</InputByString>
			<SearchStringModeOnInputByString>Begin</SearchStringModeOnInputByString>
			<FullTextSearchOnInputByString>DontUse</FullTextSearchOnInputByString>
			<ChoiceDataGetModeOnInputByString>Directly</ChoiceDataGetModeOnInputByString>
			<DefaultObjectForm/>
			<DefaultFolderForm/>
			<DefaultListForm/>
			<DefaultChoiceForm/>
			<DefaultFolderChoiceForm/>
			<AuxiliaryObjectForm/>
			<AuxiliaryFolderForm/>
			<AuxiliaryListForm/>
			<AuxiliaryChoiceForm/>
			<AuxiliaryFolderChoiceForm/>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<BasedOn/>
			<DataLockFields/>
			<DataLockControlMode>Automatic</DataLockControlMode>
			<FullTextSearch>Use</FullTextSearch>
			<ObjectPresentation/>
			<ExtendedObjectPresentation/>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
			<CreateOnInput>Use</CreateOnInput>
			<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
			<DataHistory>DontUse</DataHistory>
			<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>
			<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>
		</Properties>
$(
    $catInner = ''
    $mainR = ''
    if (-not [string]::IsNullOrWhiteSpace($MainConfigurationReferenceRoot)) {
        $cm = [System.IO.Path]::GetFullPath($MainConfigurationReferenceRoot.Trim())
        if (Test-Path -LiteralPath $cm) { $mainR = $cm }
    }
    if ([string]::IsNullOrWhiteSpace($mainR) -and $null -ne $script:StubMainConfigurationReferenceRoot -and -not [string]::IsNullOrWhiteSpace($script:StubMainConfigurationReferenceRoot)) {
        $cMain = [System.IO.Path]::GetFullPath($script:StubMainConfigurationReferenceRoot)
        if (Test-Path -LiteralPath $cMain) { $mainR = $cMain }
    }
    if (-not [string]::IsNullOrWhiteSpace($ReferenceConfigurationRoot)) {
        $refFull = [System.IO.Path]::GetFullPath($ReferenceConfigurationRoot)
        if ((Test-Path -LiteralPath $refFull)) {
            $catInner = Get-ReferenceCatalogChildObjectsInnerXml -ReferenceRootFull $refFull -ObjName $ObjName -DumpRootFull $DumpRootFull -MainConfigurationReferenceRootFull $mainR
        }
    }
    if ([string]::IsNullOrEmpty($catInner)) {
        "`t`t<ChildObjects/>"
    }
    else {
        "`t`t<ChildObjects>$catInner`r`n`t`t</ChildObjects>"
    }
)
	</Catalog>
</MetaDataObject>
"@
}

function Get-SyntheticEnumMetadataXml {
    param(
        [string]$ObjName,
        [string]$ReferenceConfigurationRoot = '',
        [string]$MainConfigurationReferenceRoot = ''
    )
    $e = [System.Security.SecurityElement]::Escape($ObjName)
    $g = New-StubGuidList 8
    $hdr = Get-MetaDataObjectFileHeader
    $refEnumId = Get-MetaObjectReferenceIdentityFromReferenceRoots -MdTag 'Enum' -ObjName $ObjName -ReferenceRootCandidates @(
        $ReferenceConfigurationRoot,
        $MainConfigurationReferenceRoot
    )
    $enumUuid = if (-not [string]::IsNullOrWhiteSpace($refEnumId.Uuid)) { $refEnumId.Uuid } else { $g[0] }
    if (-not [string]::IsNullOrWhiteSpace($refEnumId.InternalInfoOuterXml)) {
        $enumInternalBlock = (Format-InternalInfoBlockForSyntheticObject -InternalInfoOuterXml $refEnumId.InternalInfoOuterXml -LineIndent "`t`t")
    }
    else {
        $enumInternalBlock = @"
		<InternalInfo>
			<xr:GeneratedType name="EnumRef.$e" category="Ref">
				<xr:TypeId>$($g[1])</xr:TypeId>
				<xr:ValueId>$($g[2])</xr:ValueId>
			</xr:GeneratedType>
			<xr:GeneratedType name="EnumManager.$e" category="Manager">
				<xr:TypeId>$($g[3])</xr:TypeId>
				<xr:ValueId>$($g[4])</xr:ValueId>
			</xr:GeneratedType>
			<xr:GeneratedType name="EnumList.$e" category="List">
				<xr:TypeId>$($g[5])</xr:TypeId>
				<xr:ValueId>$($g[6])</xr:ValueId>
			</xr:GeneratedType>
		</InternalInfo>
"@
    }
    $enumStd = @'
			<StandardAttributes>
				<xr:StandardAttribute name="Order">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
				<xr:StandardAttribute name="Ref">
					<xr:LinkByType/>
					<xr:FillChecking>DontCheck</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>
					<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
			</StandardAttributes>
'@
    return @"
$hdr
	<Enum uuid="$enumUuid">
$enumInternalBlock
		<Properties>
			<Name>$e</Name>
			<Synonym>
				<v8:item>
					<v8:lang>ru</v8:lang>
					<v8:content>$e</v8:content>
				</v8:item>
			</Synonym>
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
$enumStd
			<Characteristics/>
			<QuickChoice>true</QuickChoice>
			<ChoiceMode>BothWays</ChoiceMode>
			<DefaultListForm/>
			<DefaultChoiceForm/>
			<AuxiliaryListForm/>
			<AuxiliaryChoiceForm/>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
			<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
		</Properties>
		<ChildObjects>
			<EnumValue uuid="$($g[7])">
				<Properties>
					<Name>__Stub</Name>
					<Synonym>
						<v8:item>
							<v8:lang>ru</v8:lang>
							<v8:content>(заглушка)</v8:content>
						</v8:item>
					</Synonym>
					<Comment/>
				</Properties>
			</EnumValue>
		</ChildObjects>
	</Enum>
</MetaDataObject>
"@
}

$script:SyntheticStubsModule = Join-Path $PSScriptRoot 'SyntheticMetadataStubs.ps1'
if (-not (Test-Path -LiteralPath $script:SyntheticStubsModule)) {
    throw "Не найден файл модулей заглушек: $script:SyntheticStubsModule"
}
. $script:SyntheticStubsModule

# Пересобирает ChildObjects корня Configuration.xml строго по файлам на диске.
# Полный Configuration.xml источника объявляет все объекты конфигурации (тысячи);
# фрагмент содержит только изменённые объекты и заглушки. Если оставить полный
# ChildObjects, конфигуратор при /LoadConfigFromFiles требует файл для каждого
# объявленного объекта («Файл объекта не существует»), а сборщик заглушек
# синтезирует тысячи неполных объектов, на которых Load падает
# («Неизвестный объект метаданных - <Тип>.<Имя>.Dimension.<…>»).
# Properties/uuid/InternalInfo существующего Configuration.xml сохраняются.
# Возвращает число изменённых строк ChildObjects (0 — файл не менялся).
function Rebuild-ConfigurationChildObjectsFromDisk {
    param([Parameter(Mandatory)][string]$DumpRootFull)
    $cfgPath = [System.IO.Path]::Combine($DumpRootFull, 'Configuration.xml')
    if (-not (Test-Path -LiteralPath $cfgPath -PathType Leaf)) { return 0 }
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $utf8Bom = [System.Text.UTF8Encoding]::new($true)
    try {
        $raw = [System.IO.File]::ReadAllBytes($cfgPath)
        $text = $utf8.GetString($raw)
        if ($raw.Length -ge 3 -and $raw[0] -eq 0xEF -and $raw[1] -eq 0xBB -and $raw[2] -eq 0xBF) {
            $text = $utf8.GetString($raw, 3, $raw.Length - 3)
        }
    }
    catch { return 0 }

    # Объекты, реально лежащие на диске: <Folder>/<Name>.xml; вложенные подсистемы исключены.
    $wanted = [System.Collections.Generic.List[object]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($mdTag in @($script:MdTypeToFolder.Keys)) {
        $folder = $script:MdTypeToFolder[$mdTag]
        $base = [System.IO.Path]::Combine($DumpRootFull, $folder)
        if (-not (Test-Path -LiteralPath $base -PathType Container)) { continue }
        foreach ($fx in @(Get-ChildItem -LiteralPath $base -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
            if ($mdTag -eq 'Subsystem') {
                $rel = $fx.FullName.Substring($base.Length).TrimStart('\', '/')
                if ($rel.Contains('\') -or $rel.Contains('/')) { continue }
            }
            $key = "$mdTag.$($fx.BaseName)"
            if ($seen.Add($key)) {
                $wanted.Add([pscustomobject]@{ Tag = $mdTag; Name = $fx.BaseName; Key = $key }) | Out-Null
            }
        }
    }
    $wantedKeys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($w in $wanted) { [void]$wantedKeys.Add($w.Key) }

    # Текущие ключи из ChildObjects корня (Configuration.xml).
    $currentKeys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $rxChild = [regex]'(?s)<ChildObjects\s*/>|<ChildObjects>(.*?)</ChildObjects>'
    $matches = $rxChild.Matches($text)
    if ($matches.Count -eq 0) { return 0 }
    $hit = $matches[$matches.Count - 1]
    if ($hit.Groups[1].Success) {
        foreach ($m in [regex]::Matches($hit.Groups[1].Value, '<([A-Za-z][A-Za-z0-9]*)>([^<]+)</\1>')) {
            [void]$currentKeys.Add("$($m.Groups[1].Value).$($m.Groups[2].Value)")
        }
    }
    $added = @($wantedKeys | Where-Object { -not $currentKeys.Contains($_) })
    $removed = @($currentKeys | Where-Object { -not $wantedKeys.Contains($_) })
    if ($added.Count -eq 0 -and $removed.Count -eq 0) { return 0 }

    $order = @($script:ConfigChildTagOrder)
    $orderIdx = @{}
    for ($i = 0; $i -lt $order.Count; $i++) { $orderIdx[$order[$i]] = $i }
    # Ordinal, как tuple-сортировка Python: культура ОС не должна расходиться с metadata_checks.py.
    $sortKeys = New-Object 'System.Collections.Generic.List[string]'
    $sortMap = @{}
    foreach ($w in $wanted) {
        $idx = if ($orderIdx.ContainsKey($w.Tag)) { $orderIdx[$w.Tag] } else { $order.Count }
        $key = '{0:D4}|{1}|{2}' -f $idx, $w.Tag, $w.Name
        [void]$sortKeys.Add($key)
        $sortMap[$key] = $w
    }
    $sortKeys.Sort([System.StringComparer]::Ordinal)
    $sorted = foreach ($key in $sortKeys) { $sortMap[$key] }
    $lines = foreach ($w in $sorted) {
        $tag = [System.Security.SecurityElement]::Escape($w.Tag)
        $nm = [System.Security.SecurityElement]::Escape($w.Name)
        "`t`t`t<$tag>$nm</$tag>"
    }
    $body = ($lines -join "`r`n")
    $replacement = "<ChildObjects>`r`n$body`r`n`t`t</ChildObjects>"
    $newText = $text.Substring(0, $hit.Index) + $replacement + $text.Substring($hit.Index + $hit.Length)
    if ($newText -ceq $text) { return 0 }
    [System.IO.File]::WriteAllText($cfgPath, $newText, $utf8Bom)
    return ($added.Count + $removed.Count)
}

function Test-SyntheticRegisterStubText {
    param([Parameter(Mandatory)][string]$Text)
    $dims = [regex]::Matches($Text, '(?s)<Dimension\s+uuid="[^"]*">.*?<Name>([^<]+)</Name>')
    $ress = [regex]::Matches($Text, '(?s)<Resource\s+uuid="[^"]*">.*?<Name>([^<]+)</Name>')
    if ($dims.Count -ne 1 -or $ress.Count -ne 1) { return $false }
    $dim = $dims[0].Groups[1].Value.Trim()
    $res = $ress[0].Groups[1].Value.Trim()
    return (($dim -eq 'Ключ' -or $dim -eq 'Измерение') -and ($res -eq 'Значение' -or $res -eq 'Сумма'))
}

function Repair-SyntheticRegisterMetadataFromReference {
    param(
        [Parameter(Mandatory)][string]$DumpRootFull,
        [Parameter(Mandatory)][string]$ReferenceRootFull,
        [string]$AdditionalReferenceRootFull = '',
        # Пусто — байты эталона как есть. Непусто — convert к этой версии (явный -DumpFormatVersion).
        [string]$TargetDumpFormatVersion = ''
    )
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    $refPrimary = ''
    $rp = [System.IO.Path]::GetFullPath($ReferenceRootFull)
    if (Test-Path -LiteralPath $rp) { $refPrimary = $rp }
    $refAdd = ''
    if (-not [string]::IsNullOrWhiteSpace($AdditionalReferenceRootFull)) {
        $ra = [System.IO.Path]::GetFullPath($AdditionalReferenceRootFull)
        if ((Test-Path -LiteralPath $ra) -and ($ra -cne $refPrimary)) { $refAdd = $ra }
    }
    if ([string]::IsNullOrWhiteSpace($refPrimary) -and [string]::IsNullOrWhiteSpace($refAdd)) { return }
    foreach ($pair in @(
            @{ Tag = 'InformationRegister'; Folder = 'InformationRegisters' }
            @{ Tag = 'AccumulationRegister'; Folder = 'AccumulationRegisters' }
        )) {
        $dDir = [System.IO.Path]::Combine($DumpRootFull, $pair.Folder)
        if (-not (Test-Path -LiteralPath $dDir)) { continue }
        foreach ($fx in @(Get-ChildItem -LiteralPath $dDir -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
            $refXml = ''
            if (-not [string]::IsNullOrWhiteSpace($refPrimary)) {
                $cand = [System.IO.Path]::Combine($refPrimary, $pair.Folder, $fx.Name)
                if (Test-Path -LiteralPath $cand) { $refXml = $cand }
            }
            if ([string]::IsNullOrWhiteSpace($refXml) -and -not [string]::IsNullOrWhiteSpace($refAdd)) {
                $cand = [System.IO.Path]::Combine($refAdd, $pair.Folder, $fx.Name)
                if (Test-Path -LiteralPath $cand) { $refXml = $cand }
            }
            if ([string]::IsNullOrWhiteSpace($refXml)) { continue }
            try {
                $cur = [System.IO.File]::ReadAllText($fx.FullName, $utf8)
            }
            catch { continue }
            if (-not (Test-SyntheticRegisterStubText -Text $cur)) { continue }
            try {
                if ([string]::IsNullOrWhiteSpace($TargetDumpFormatVersion)) {
                    [System.IO.File]::Copy($refXml, $fx.FullName, $true)
                }
                else {
                    $raw = [System.IO.File]::ReadAllText($refXml, $utf8)
                    $fixed = Convert-ConfigDumpXmlToFormatVersion -XmlText $raw -DumpFormatVersion $TargetDumpFormatVersion
                    [System.IO.File]::WriteAllText($fx.FullName, $fixed, $utf8Bom)
                }
                Write-Verbose "Заменена синтетическая заглушка регистра эталоном: $($pair.Tag) $($fx.BaseName)"
            }
            catch {
                Write-Warning "Не удалось заменить заглушку регистра $($fx.Name) из эталона: $($_.Exception.Message)"
            }
        }
    }
    $dtDir = [System.IO.Path]::Combine($DumpRootFull, 'DefinedTypes')
    if (Test-Path -LiteralPath $dtDir) {
        foreach ($fx in @(Get-ChildItem -LiteralPath $dtDir -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
            $refXml = ''
            if (-not [string]::IsNullOrWhiteSpace($refPrimary)) {
                $cand = [System.IO.Path]::Combine($refPrimary, 'DefinedTypes', $fx.Name)
                if (Test-Path -LiteralPath $cand) { $refXml = $cand }
            }
            if ([string]::IsNullOrWhiteSpace($refXml) -and -not [string]::IsNullOrWhiteSpace($refAdd)) {
                $cand = [System.IO.Path]::Combine($refAdd, 'DefinedTypes', $fx.Name)
                if (Test-Path -LiteralPath $cand) { $refXml = $cand }
            }
            if ([string]::IsNullOrWhiteSpace($refXml)) { continue }
            try {
                $cur = [System.IO.File]::ReadAllText($fx.FullName, $utf8)
            }
            catch { continue }
            if ($cur -notmatch '<DefinedType\b') { continue }
            if ($cur -notmatch '<v8:Type>xs:string</v8:Type>\s*<v8:StringQualifiers>\s*<v8:Length>500</v8:Length>') { continue }
            try {
                $raw = [System.IO.File]::ReadAllText($refXml, $utf8)
                $fixed = Rewrite-StubGuidsInMetadataFragment -Fragment $raw -PreserveXrTypeAndValueIds
                [System.IO.File]::WriteAllText($fx.FullName, $fixed, $utf8Bom)
                Write-Verbose "Заменена синтетическая заглушка DefinedType эталоном: $($fx.BaseName)"
            }
            catch {
                Write-Warning "Не удалось заменить заглушку DefinedType $($fx.Name) из эталона: $($_.Exception.Message)"
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($refAdd)) {
        $siDump = [System.IO.Path]::Combine($DumpRootFull, 'StyleItems')
        $siRef = [System.IO.Path]::Combine($refAdd, 'StyleItems')
        if ((Test-Path -LiteralPath $siDump) -and (Test-Path -LiteralPath $siRef)) {
            foreach ($fx in @(Get-ChildItem -LiteralPath $siDump -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
                $src = [System.IO.Path]::Combine($siRef, $fx.Name)
                if (-not (Test-Path -LiteralPath $src)) { continue }
                try {
                    $raw = [System.IO.File]::ReadAllText($src, $utf8)
                    $fixed = Rewrite-StubGuidsInMetadataFragment -Fragment $raw -PreserveXrTypeAndValueIds
                    [System.IO.File]::WriteAllText($fx.FullName, $fixed, $utf8Bom)
                    Write-Verbose "StyleItem replaced from main configuration dump: $($fx.Name)"
                }
                catch {
                    Write-Warning "StyleItem merge from main failed: $($fx.Name) — $($_.Exception.Message)"
                }
            }
        }
    }
}

function Get-CollectionCount {
    param($Collection)
    if ($null -eq $Collection) { return 0 }
    if ($Collection -is [System.Collections.ICollection]) { return $Collection.Count }
    return (@($Collection)).Length
}

function Get-RegisterObjectRefsPresentInDump {
    param([Parameter(Mandatory)][string]$DumpRootFull)
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($spec in @(
            @{ Folder = 'AccumulationRegisters'; Prefix = 'AccumulationRegister' }
            @{ Folder = 'AccountingRegisters'; Prefix = 'AccountingRegister' }
            @{ Folder = 'InformationRegisters'; Prefix = 'InformationRegister' }
        )) {
        $dir = [System.IO.Path]::Combine($DumpRootFull, $spec.Folder)
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($fx in @(Get-ChildItem -LiteralPath $dir -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
            [void]$set.Add("$($spec.Prefix).$($fx.BaseName)")
        }
    }
    return $set
}

function Get-RegisterRefsInDocumentRegisterRecords {
    param([Parameter(Mandatory)][string]$Text)
    $refs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $m = [regex]::Match($Text, '(?s)<RegisterRecords>\s*(.*?)\s*</RegisterRecords>')
    if ($m.Success) {
        foreach ($im in [regex]::Matches($m.Groups[1].Value, 'xr:MDObjectRef">([^<]+)<')) {
            [void]$refs.Add($im.Groups[1].Value.Trim())
        }
    }
    return $refs
}

function Format-DocumentRegisterRecordsBlock {
    param([Parameter(Mandatory)][string[]]$RegisterRefs)
    $sorted = @($RegisterRefs | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object -Unique)
    if ($sorted.Count -eq 0) {
        return "`t`t`t<RegisterRecords/>"
    }
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine("`t`t`t<RegisterRecords>")
    foreach ($r in $sorted) {
        [void]$sb.AppendLine("`t`t`t`t<xr:Item xsi:type=`"xr:MDObjectRef`">$r</xr:Item>")
    }
    [void]$sb.Append("`t`t`t</RegisterRecords>")
    return $sb.ToString()
}

function Set-DocumentRegisterRecordsInXml {
    param(
        [Parameter(Mandatory)][string]$Text,
        [Parameter(Mandatory)][string]$NewBlock
    )
    if ($Text -match '(?s)<RegisterRecords\s*/>') {
        return [regex]::Replace($Text, '(?s)\s*<RegisterRecords\s*/>', "`r`n$NewBlock", 1)
    }
    if ($Text -match '(?s)<RegisterRecords>') {
        return [regex]::Replace($Text, '(?s)\s*<RegisterRecords>.*?</RegisterRecords>', "`r`n$NewBlock", 1)
    }
    return $Text
}

function Resolve-ReferenceDocumentXmlPath {
    param(
        [string]$ReferenceRootFull,
        [string]$AdditionalReferenceRootFull,
        [Parameter(Mandatory)][string]$DocumentFileName
    )
    foreach ($root in @($ReferenceRootFull, $AdditionalReferenceRootFull)) {
        if ([string]::IsNullOrWhiteSpace($root)) { continue }
        $cand = [System.IO.Path]::Combine([System.IO.Path]::GetFullPath($root), 'Documents', $DocumentFileName)
        if (Test-Path -LiteralPath $cand) { return $cand }
    }
    return ''
}

function Repair-DocumentRegisterRecordsFromReference {
    param(
        [Parameter(Mandatory)][string]$DumpRootFull,
        [Parameter(Mandatory)][string]$ReferenceRootFull,
        [string]$AdditionalReferenceRootFull = ''
    )
    $refPrimary = ''
    if (-not [string]::IsNullOrWhiteSpace($ReferenceRootFull)) {
        $rp = [System.IO.Path]::GetFullPath($ReferenceRootFull)
        if (Test-Path -LiteralPath $rp) { $refPrimary = $rp }
    }
    $refAdd = ''
    if (-not [string]::IsNullOrWhiteSpace($AdditionalReferenceRootFull)) {
        $ra = [System.IO.Path]::GetFullPath($AdditionalReferenceRootFull)
        if ((Test-Path -LiteralPath $ra) -and ($ra -cne $refPrimary)) { $refAdd = $ra }
    }
    if ([string]::IsNullOrWhiteSpace($refPrimary) -and [string]::IsNullOrWhiteSpace($refAdd)) { return 0 }

    $regInDump = Get-RegisterObjectRefsPresentInDump -DumpRootFull $DumpRootFull
    if ((Get-CollectionCount $regInDump) -eq 0) { return 0 }

    $docsDir = [System.IO.Path]::Combine($DumpRootFull, 'Documents')
    if (-not (Test-Path -LiteralPath $docsDir)) { return 0 }

    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    $patched = 0

    foreach ($fx in @(Get-ChildItem -LiteralPath $docsDir -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
        $refPath = Resolve-ReferenceDocumentXmlPath -ReferenceRootFull $refPrimary -AdditionalReferenceRootFull $refAdd -DocumentFileName $fx.Name
        if ([string]::IsNullOrWhiteSpace($refPath)) { continue }
        try {
            $refText = [System.IO.File]::ReadAllText($refPath, $utf8)
            $dumpText = [System.IO.File]::ReadAllText($fx.FullName, $utf8)
        }
        catch { continue }

        $refRegs = Get-RegisterRefsInDocumentRegisterRecords -Text $refText
        if ((Get-CollectionCount $refRegs) -eq 0) { continue }
        $targetRegs = @($refRegs | Where-Object { $regInDump.Contains($_) })
        if ($targetRegs.Count -eq 0) { continue }

        $currentRegs = Get-RegisterRefsInDocumentRegisterRecords -Text $dumpText
        if ($null -eq $currentRegs) {
            $currentRegs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        }
        $missing = @($targetRegs | Where-Object { -not $currentRegs.Contains($_) })
        if ($missing.Count -eq 0) { continue }

        $mergedSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($r in $currentRegs) {
            if (-not [string]::IsNullOrWhiteSpace([string]$r)) { [void]$mergedSet.Add([string]$r) }
        }
        foreach ($r in $targetRegs) {
            if (-not [string]::IsNullOrWhiteSpace([string]$r)) { [void]$mergedSet.Add([string]$r) }
        }
        $newBlock = Format-DocumentRegisterRecordsBlock -RegisterRefs @([string[]]@($mergedSet | Sort-Object))
        $fixed = Set-DocumentRegisterRecordsInXml -Text $dumpText -NewBlock $newBlock
        if ($fixed -ceq $dumpText) { continue }
        try {
            [System.IO.File]::WriteAllText($fx.FullName, $fixed, $utf8Bom)
            $patched++
            Write-Verbose "RegisterRecords восстановлены: Documents/$($fx.Name)"
        }
        catch {
            Write-Warning "Не удалось обновить RegisterRecords в Documents/$($fx.Name): $($_.Exception.Message)"
        }
    }

    return $patched
}

function Repair-ExtensionManagedFormXmlForFileLoad {
    param([Parameter(Mandatory)][string]$DumpRootFull)
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    $files = @(Get-ChildItem -LiteralPath $DumpRootFull -Recurse -Filter 'Form.xml' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match '\\Forms\\[^\\]+\\Ext\\Form\.xml$' })
    $nPatched = 0
    foreach ($f in $files) {
        try {
            $t = [System.IO.File]::ReadAllText($f.FullName, $utf8)
        }
        catch { continue }
        $orig = $t
        $t = $t.Replace('Form.Command.ПровестиИЗакрыть', 'Form.StandardCommand.PostAndClose')
        $t = $t.Replace('Form.Command.ЗаписатьДокумент', 'Form.StandardCommand.Write')
        $t = $t.Replace('Form.Command.ПровестиДокумент', 'Form.StandardCommand.Post')
        $t = $t.Replace('>style:BorderColor<', '>#A9A9A9<')
        $t = $t.Replace('>style:FormBackColor<', '>#FFFFFF<')
        $t = $t.Replace('>style:ToolTipBackColor<', '>#FFFFE1<')
        # Команды внешних объектов, которых нет во фрагменте расширения — иначе модалка конфигуратора.
        $t = [regex]::Replace($t, '(?s)<CommandName>\s*DataProcessor\.[^<]+</CommandName>', '<CommandName/>')
        if ($orig -match 'Form\.Command\.(ПровестиИЗакрыть|ЗаписатьДокумент|ПровестиДокумент)') {
            $t = [regex]::Replace($t, '(?m)^\t*<ExcludedCommand>Post</ExcludedCommand>\s*\r?\n', '')
            $t = [regex]::Replace($t, '(?m)^\t*<ExcludedCommand>PostAndClose</ExcludedCommand>\s*\r?\n', '')
            $t = [regex]::Replace($t, '(?m)^\t*<ExcludedCommand>Write</ExcludedCommand>\s*\r?\n', '')
        }
        if ($t -cne $orig) {
            [System.IO.File]::WriteAllText($f.FullName, $t, $utf8Bom)
            $nPatched++
        }
    }
    if ($nPatched -gt 0) {
        Write-Host "Extension forms: patched $nPatched Form.xml for load-from-files (commands/styles)." -ForegroundColor DarkCyan
    }
}

function Repair-SingleExtensionMetaXmlAdoptedTypes {
    param(
        [Parameter(Mandatory)][string]$ExtensionXmlPath,
        [Parameter(Mandatory)][string]$MainXmlPath,
        [Parameter(Mandatory)][string]$NamespaceUri
    )
    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    [xml]$docExt = New-Object System.Xml.XmlDocument
    $docExt.PreserveWhitespace = $true
    $docExt.Load($ExtensionXmlPath)
    [xml]$docMain = New-Object System.Xml.XmlDocument
    $docMain.PreserveWhitespace = $true
    $docMain.Load($MainXmlPath)
    $ns = New-Object System.Xml.XmlNamespaceManager($docExt.NameTable)
    $ns.AddNamespace('m', $NamespaceUri)
    $nsMain = New-Object System.Xml.XmlNamespaceManager($docMain.NameTable)
    $nsMain.AddNamespace('m', $NamespaceUri)
    $attrsExt = @($docExt.SelectNodes("//m:Attribute[m:Properties/m:ObjectBelonging='Adopted' and m:Properties/m:ExtendedConfigurationObject[string-length(normalize-space(text()))>0]]", $ns))
    if ($attrsExt.Count -eq 0) { return 0 }
    $patched = 0
    foreach ($attrExt in $attrsExt) {
        $extObjNd = $attrExt.SelectSingleNode('m:Properties/m:ExtendedConfigurationObject', $ns)
        if ($null -eq $extObjNd) { continue }
        $baseUuid = $extObjNd.InnerText.Trim()
        if ([string]::IsNullOrWhiteSpace($baseUuid)) { continue }
        $attrMain = $null
        foreach ($cand in @($docMain.SelectNodes('//m:Attribute', $nsMain))) {
            if ($cand -isnot [System.Xml.XmlElement]) { continue }
            $u = $cand.GetAttribute('uuid')
            if ($u -ceq $baseUuid) {
                $attrMain = $cand
                break
            }
        }
        if ($null -eq $attrMain) { continue }
        $typeMainNd = $attrMain.SelectSingleNode('m:Properties/m:Type', $nsMain)
        if ($null -eq $typeMainNd) { continue }
        $propExt = $attrExt.SelectSingleNode('m:Properties', $ns)
        if ($null -eq $propExt) { continue }
        $typeExt = $propExt.SelectSingleNode('m:Type', $ns)
        $imported = [System.Xml.XmlNode]$docExt.ImportNode([System.Xml.XmlNode]$typeMainNd.CloneNode($true), $true)
        if ($null -ne $typeExt) {
            $null = $propExt.ReplaceChild($imported, $typeExt)
        }
        else {
            $null = $propExt.AppendChild($imported)
        }
        $patched++
    }
    if ($patched -gt 0) {
        $xwSettings = New-Object System.Xml.XmlWriterSettings
        $xwSettings.CloseOutput = $true
        $xwSettings.Encoding = $utf8Bom
        $xwSettings.Indent = $false
        $xwSettings.OmitXmlDeclaration = $false
        $xwSettings.NewLineHandling = [System.Xml.NewLineHandling]::None
        $w = [System.Xml.XmlWriter]::Create($ExtensionXmlPath, $xwSettings)
        try {
            $docExt.Save($w)
        }
        finally {
            $w.Dispose()
        }
    }
    return $patched
}

function Repair-ExtensionAdoptedAttributeTypesFromMain {
    param(
        [Parameter(Mandatory)][string]$ExtensionDumpRootFull,
        [Parameter(Mandatory)][string]$MainConfigurationRootFull
    )
    $extRoot = [System.IO.Path]::GetFullPath($ExtensionDumpRootFull)
    $mainRoot = [System.IO.Path]::GetFullPath($MainConfigurationRootFull)
    if (-not (Test-Path -LiteralPath $mainRoot)) {
        Write-Warning "Repair adopted types: каталог основной конфигурации не найден: $mainRoot"
        return 0
    }
    $nsUri = 'http://v8.1c.ru/8.3/MDClasses'
    $folders = @(
        'Documents'
        'Catalogs'
        'ChartsOfCharacteristicTypes'
        'ChartsOfAccounts'
        'ChartsOfCalculationTypes'
    )
    $nPatched = 0
    foreach ($folder in $folders) {
        $dExt = [System.IO.Path]::Combine($extRoot, $folder)
        if (-not (Test-Path -LiteralPath $dExt)) { continue }
        foreach ($fx in @(Get-ChildItem -LiteralPath $dExt -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
            $mainXml = [System.IO.Path]::Combine($mainRoot, $folder, $fx.Name)
            if (-not (Test-Path -LiteralPath $mainXml)) { continue }
            try {
                $nPatched += Repair-SingleExtensionMetaXmlAdoptedTypes -ExtensionXmlPath $fx.FullName -MainXmlPath $mainXml -NamespaceUri $nsUri
            }
            catch {
                Write-Warning "Repair adopted types: $($fx.Name) — $($_.Exception.Message)"
            }
        }
    }
    if ($nPatched -gt 0) {
        Write-Host "Расширение: для унаследованных реквизитов (Adopted) подставлен <Type> из основной выгрузки: $nPatched реквизит(ов)." -ForegroundColor DarkCyan
    }
    return $nPatched
}

function Invoke-RepairExtensionAdoptedTypesIfApplicable {
    param(
        [Parameter(Mandatory)][string]$DumpRootFull,
        [string]$MainConfigurationReferenceRootParam = '',
        [switch]$AsConfigurationExtension,
        [switch]$SkipRepairExtensionAdoptedTypesFromMain
    )
    if ($SkipRepairExtensionAdoptedTypesFromMain) { return }
    $leaf = Split-Path -Leaf $DumpRootFull
    $extRoot = $script:ExtensionRootName
    $isExtByName = (-not [string]::IsNullOrWhiteSpace($extRoot) -and $leaf -eq $extRoot)
    if (-not $isExtByName -and -not $AsConfigurationExtension) { return }
    $main = ''
    if (-not [string]::IsNullOrWhiteSpace($MainConfigurationReferenceRootParam)) {
        $c = [System.IO.Path]::GetFullPath($MainConfigurationReferenceRootParam.Trim())
        if (Test-Path -LiteralPath $c) { $main = $c }
    }
    if ([string]::IsNullOrWhiteSpace($main)) {
        $par = Split-Path -Parent $DumpRootFull
        if (-not [string]::IsNullOrWhiteSpace($par) -and -not [string]::IsNullOrWhiteSpace($script:MainConfigRootName)) {
            $sib = [System.IO.Path]::Combine($par, $script:MainConfigRootName)
            if (Test-Path -LiteralPath $sib) {
                $main = [System.IO.Path]::GetFullPath($sib)
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($main)) {
        Write-Verbose ("Repair adopted types: основная выгрузка ({0}) не найдена — пропуск." -f $script:MainConfigRootName)
        return
    }
    $null = Repair-ExtensionAdoptedAttributeTypesFromMain -ExtensionDumpRootFull $DumpRootFull -MainConfigurationRootFull $main
}

function Write-SyntheticMetadataStub {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [string]$DumpRootFull,
        [string]$MdTag,
        [string]$ObjName,
        [ValidateSet('String', 'Boolean')]
        [string]$ConstantStubScalar = 'String',
        [string]$ReferenceConfigurationRoot = '',
        [string]$MainConfigurationReferenceRoot = ''
    )
    if (-not $script:MdTypeToFolder.ContainsKey($MdTag)) { return $false }
    if ($MdTag -eq 'StyleItem' -and (Test-IsPlatformBuiltinStyleItemName -Name $ObjName)) {
        return $false
    }
    if ($MdTag -eq 'FunctionalOption') {
        if (-not (Test-MetadataObjectPresentInDump -DumpRootFull $DumpRootFull -MdTag 'Constant' -ObjName $ObjName)) {
            $null = Write-SyntheticMetadataStub -DumpRootFull $DumpRootFull -MdTag 'Constant' -ObjName $ObjName -ConstantStubScalar 'Boolean' -ReferenceConfigurationRoot $ReferenceConfigurationRoot -MainConfigurationReferenceRoot $MainConfigurationReferenceRoot
        }
    }
    $body = $null
    foreach ($refCandidate in @($ReferenceConfigurationRoot, $MainConfigurationReferenceRoot)) {
        if ([string]::IsNullOrWhiteSpace($refCandidate) -or -not [string]::IsNullOrEmpty($body)) { continue }
        $refFull = [System.IO.Path]::GetFullPath($refCandidate)
        if (-not (Test-Path -LiteralPath $refFull)) { continue }
        if ($MdTag -in @(
                'InformationRegister', 'AccumulationRegister', 'AccountingRegister', 'CalculationRegister',
                'EventSubscription', 'ScheduledJob', 'DocumentJournal', 'BusinessProcess',
                'ChartOfCalculationTypes', 'Task'
            )) {
            $regFolder = $script:MdTypeToFolder[$MdTag]
            $refReg = [System.IO.Path]::Combine($refFull, $regFolder, "$ObjName.xml")
            if (Test-Path -LiteralPath $refReg) {
                try {
                    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
                    $rawReg = [System.IO.File]::ReadAllText($refReg, $utf8NoBom)
                    $body = Rewrite-StubGuidsInMetadataFragment -Fragment $rawReg -PreserveXrTypeAndValueIds
                }
                catch {
                    Write-Warning "Эталон регистра не прочитан ($MdTag.$ObjName): $refReg — $($_.Exception.Message)"
                }
            }
        }
        if ($MdTag -eq 'DefinedType' -and [string]::IsNullOrEmpty($body)) {
            $refDt = [System.IO.Path]::Combine($refFull, 'DefinedTypes', "$ObjName.xml")
            if (Test-Path -LiteralPath $refDt) {
                try {
                    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
                    $rawDt = [System.IO.File]::ReadAllText($refDt, $utf8NoBom)
                    $body = Rewrite-StubGuidsInMetadataFragment -Fragment $rawDt -PreserveXrTypeAndValueIds
                }
                catch {
                    Write-Warning "Эталон определяемого типа не прочитан ($MdTag.$ObjName): $refDt — $($_.Exception.Message)"
                }
            }
        }
        if ($MdTag -in @('StyleItem', 'CommonPicture') -and [string]::IsNullOrEmpty($body)) {
            $subFolder = $script:MdTypeToFolder[$MdTag]
            $refFile = [System.IO.Path]::Combine($refFull, $subFolder, "$ObjName.xml")
            if ($MdTag -eq 'StyleItem' -and (Test-IsPlatformBuiltinStyleItemName -Name $ObjName)) {
                $refFile = $null
            }
            if ($null -ne $refFile -and (Test-Path -LiteralPath $refFile)) {
                try {
                    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
                    $rawSi = [System.IO.File]::ReadAllText($refFile, $utf8NoBom)
                    $body = Rewrite-StubGuidsInMetadataFragment -Fragment $rawSi -PreserveXrTypeAndValueIds
                }
                catch {
                    Write-Warning "Эталон не прочитан ($MdTag.$ObjName): $refFile — $($_.Exception.Message)"
                }
            }
        }
    }
    if ([string]::IsNullOrEmpty($body)) {
        $body = if ($MdTag -eq 'Constant') {
            Get-SyntheticMetadataBodyXml -MdTag $MdTag -ObjName $ObjName -ConstantStubScalar $ConstantStubScalar -ReferenceConfigurationRoot $ReferenceConfigurationRoot -MainConfigurationReferenceRoot $MainConfigurationReferenceRoot -DumpRootFull $DumpRootFull
        }
        else {
            Get-SyntheticMetadataBodyXml -MdTag $MdTag -ObjName $ObjName -ReferenceConfigurationRoot $ReferenceConfigurationRoot -MainConfigurationReferenceRoot $MainConfigurationReferenceRoot -DumpRootFull $DumpRootFull
        }
    }
    if ([string]::IsNullOrEmpty($body)) { return $false }
    $folder = $script:MdTypeToFolder[$MdTag]
    $dstDir = [System.IO.Path]::Combine($DumpRootFull, $folder)
    $dstXml = [System.IO.Path]::Combine($dstDir, "$ObjName.xml")
    if (Test-Path -LiteralPath $dstXml) {
        Write-Warning "Заглушка не записана: уже существует $dstXml"
        return $false
    }
    if (-not (Test-Path -LiteralPath $dstDir)) {
        if ($PSCmdlet.ShouldProcess($dstDir, 'Создать каталог типа (синтетическая заглушка)')) {
            New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
        }
    }
    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    if ($PSCmdlet.ShouldProcess($dstXml, "Записать синтетическую заглушку $MdTag.$ObjName")) {
        $body = Convert-ConfigDumpXmlToFormatVersion -XmlText $body -DumpFormatVersion $script:DumpFormatVersion
        [System.IO.File]::WriteAllText($dstXml, $body, $utf8Bom)
    }
    if ($MdTag -eq 'CommonModule') {
        $extDir = [System.IO.Path]::Combine($dstDir, $ObjName, 'Ext')
        $extBsl = [System.IO.Path]::Combine($extDir, 'Module.bsl')
        if (-not (Test-Path -LiteralPath $extBsl)) {
            if ($PSCmdlet.ShouldProcess($extBsl, 'Создать пустой модуль CommonModule (заглушка)')) {
                if (-not (Test-Path -LiteralPath $extDir)) {
                    New-Item -ItemType Directory -Path $extDir -Force | Out-Null
                }
                [System.IO.File]::WriteAllText($extBsl, "// Автозаглушка`r`n", $utf8Bom)
            }
        }
    }
    return $true
}

function Test-XmlFileLikelyHasMetaDataObject {
    param([Parameter(Mandatory)][string]$Path)
    try {
        $fs = [System.IO.File]::OpenRead($Path)
        try {
            $buf = New-Object byte[] 262144
            $n = $fs.Read($buf, 0, 65536)
            if ($n -lt 12) { return $false }
            $txt = [System.Text.Encoding]::UTF8.GetString($buf, 0, $n)
            return $txt.Contains('<MetaDataObject')
        }
        finally {
            $fs.Dispose()
        }
    }
    catch {
        return $true
    }
}

function Get-ResolvedDescriptorList {
    param(
        [string]$DumpRootFull,
        # После каскада заглушек — те же пути, что уже прочитаны (без второго Get-ChildItem -Recurse).
        [string[]]$XmlFullPaths = @()
    )
    $dumpNorm = [System.IO.Path]::GetFullPath($DumpRootFull)
    $descriptors = [System.Collections.Generic.List[object]]::new()
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $nFiltered = 0
    # Ускоренный обход файлов: PowerShell Get-ChildItem -Recurse -File на тысячах файлов очень медленный.
    # Используем System.IO.Directory::EnumerateFiles.
    $allXml = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
    try {
        foreach ($fp in [System.IO.Directory]::EnumerateFiles($DumpRootFull, "*.xml", [System.IO.SearchOption]::AllDirectories)) {
            $allXml.Add([System.IO.FileInfo]::new($fp))
        }
    }
    catch {
        Write-Warning "Ошибка при перечислении XML файлов в ${DumpRootFull}: $_"
    }

    if ($null -ne $XmlFullPaths -and $XmlFullPaths.Length -gt 0) {
        $prefilter = $XmlFullPaths.Length -gt 400
        foreach ($fp in $XmlFullPaths) {
            if ([string]::IsNullOrWhiteSpace($fp)) { continue }
            if (-not (Test-Path -LiteralPath $fp)) { continue }
            $full = [System.IO.Path]::GetFullPath($fp)
            $leaf = [System.IO.Path]::GetFileName($full)
            $dir = [System.IO.Path]::GetDirectoryName($full)
            if ($leaf -eq 'Configuration.xml' -and [string]::Equals($dir, $dumpNorm, [StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($prefilter -and -not (Test-XmlFileLikelyHasMetaDataObject -Path $full)) { $nFiltered++; continue }
            $d = Read-MetaDescriptor -XmlPath $full
            if ($null -ne $d) { $descriptors.Add($d) | Out-Null }
        }
    }
    else {
        foreach ($file in $allXml) {
            if ($file.Name -eq 'Configuration.xml' -and $file.DirectoryName -eq $DumpRootFull) { continue }
            if (-not (Test-XmlFileLikelyHasMetaDataObject -Path $file.FullName)) { $nFiltered++; continue }
            $d = Read-MetaDescriptor -XmlPath $file.FullName
            if ($null -ne $d) { $descriptors.Add($d) | Out-Null }
        }
    }
    $sw.Stop()
    Write-Verbose "Get-ResolvedDescriptorList: прочитано xml: $($descriptors.Count), отброшено без MetaDataObject: $nFiltered, время: $($sw.ElapsedMilliseconds) мс."
    
    # Имя объекта не уникально между типами метаданных (один leaf у разных MdType — разные объекты).
    $grouped = $descriptors | Group-Object -Property MdType, Name
    $resolved = [System.Collections.Generic.List[object]]::new()
    foreach ($g in $grouped) {
        $list = @($g.Group)
        $types = @($list | Select-Object -ExpandProperty MdType -Unique)
        if ($types.Count -gt 1) {
            $nm = $list[0].Name
            throw "Конфликт: для '$nm' найдены дескрипторы с разными типами: $($types -join ', ')"
        }
        $expectedFolder = $list[0].FolderName
        $best = $list | Sort-Object {
            $rel = Get-RelPath -Root $DumpRootFull -Path $_.MainFile.FullName
            $seg = if ($rel) { ($rel -split '[\\/]')[0] } else { '' }
            if ($seg -eq $expectedFolder) { 0 } else { 1 }
        }, { $_.MainFile.FullName } | Select-Object -First 1
        $resolved.Add($best) | Out-Null
    }
    return $resolved.ToArray()
}

# Ссылки вида Enum.<Имя>.EnumValue.<Значение> (предопределённые элементы перечисления).
# Один кодовый путь с Get-EnumPredefinedAndMetadataRefTableFromFragmentFiles (без дублирования чтения файлов).
function Get-EnumPredefinedRefsFromFragmentFiles {
    param([System.IO.FileInfo[]]$Files = @())
    $merged = Get-EnumPredefinedAndMetadataRefTableFromFragmentFiles -Files $Files
    return $merged.EnumToValues
}

function Get-ExistingEnumValueNamesFromChildObjects {
    param([System.Xml.XmlElement]$ChildObjectsEl)
    $names = @{}
    foreach ($n in $ChildObjectsEl.ChildNodes) {
        if ($n.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        if ($n.LocalName -ne 'EnumValue') { continue }
        foreach ($p in $n.ChildNodes) {
            if ($p.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
            if ($p.LocalName -ne 'Properties') { continue }
            foreach ($c in $p.ChildNodes) {
                if ($c.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
                if ($c.LocalName -eq 'Name' -and $c.InnerText) {
                    $names[$c.InnerText.Trim()] = $true
                }
            }
        }
    }
    return $names
}

function Add-PredefinedEnumValuesToDump {
    param(
        [string]$DumpRootFull,
        [System.Collections.IDictionary]$EnumToValues
    )
    if ($null -eq $EnumToValues -or $EnumToValues.Count -eq 0) { return 0 }
    $totalAdded = 0
    $nsMd = 'http://v8.1c.ru/8.3/MDClasses'
    $nsV8 = 'http://v8.1c.ru/8.1/data/core'
    foreach ($enumName in @($EnumToValues.Keys)) {
        $neededSet = $EnumToValues[$enumName]
        if ($null -eq $neededSet) { continue }
        if ($neededSet -isnot [hashtable]) { continue }
        if ($neededSet.Count -eq 0) { continue }
        $xmlPath = [System.IO.Path]::Combine($DumpRootFull, 'Enums', "$enumName.xml")
        if (-not (Test-Path -LiteralPath $xmlPath)) { continue }

        $doc = New-Object System.Xml.XmlDocument
        try {
            $doc.PreserveWhitespace = $true
            $doc.Load($xmlPath)
        }
        catch {
            Write-Warning "Не удалось прочитать $xmlPath : $($_.Exception.Message)"
            continue
        }

        $enumEl = $null
        foreach ($n in $doc.DocumentElement.ChildNodes) {
            if ($n.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
            if ($n.LocalName -eq 'Enum') { $enumEl = $n; break }
        }
        if ($null -eq $enumEl) { continue }

        $childObjects = $null
        foreach ($n in $enumEl.ChildNodes) {
            if ($n.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
            if ($n.LocalName -eq 'ChildObjects') { $childObjects = $n; break }
        }
        if ($null -eq $childObjects) { continue }

        $existing = Get-ExistingEnumValueNamesFromChildObjects -ChildObjectsEl $childObjects
        $addedThisFile = 0

        foreach ($vn in @($neededSet.Keys)) {
            if ($existing.ContainsKey($vn)) { continue }

            $newGuid = [guid]::NewGuid().ToString()
            $ev = $doc.CreateElement('EnumValue', $nsMd)
            $null = $ev.SetAttribute('uuid', $newGuid)

            $props = $doc.CreateElement('Properties', $nsMd)
            $nameEl = $doc.CreateElement('Name', $nsMd)
            $nameEl.InnerText = $vn

            $syn = $doc.CreateElement('Synonym', $nsMd)
            $item = $doc.CreateElement('v8', 'item', $nsV8)
            $lang = $doc.CreateElement('v8', 'lang', $nsV8)
            $lang.InnerText = 'ru'
            $null = $item.AppendChild($lang)
            $content = $doc.CreateElement('v8', 'content', $nsV8)
            $content.InnerText = $vn
            $null = $item.AppendChild($content)
            $null = $syn.AppendChild($item)

            $comment = $doc.CreateElement('Comment', $nsMd)
            $null = $props.AppendChild($nameEl)
            $null = $props.AppendChild($syn)
            $null = $props.AppendChild($comment)
            $null = $ev.AppendChild($props)
            $null = $childObjects.AppendChild($ev)

            $existing[$vn] = $true
            $addedThisFile++
        }

        if ($addedThisFile -gt 0) {
            try {
                $settings = New-Object System.Xml.XmlWriterSettings
                $settings.Indent = $true
                $settings.IndentChars = "`t"
                $settings.NewLineChars = "`r`n"
                $settings.Encoding = New-Object System.Text.UTF8Encoding $true
                $settings.OmitXmlDeclaration = $false
                $w = [System.Xml.XmlWriter]::Create($xmlPath, $settings)
                try {
                    $doc.Save($w)
                }
                finally {
                    $w.Dispose()
                }
                $totalAdded += $addedThisFile
            }
            catch {
                Write-Warning "Не удалось сохранить $xmlPath : $($_.Exception.Message)"
            }
        }
    }
    return $totalAdded
}

# --- main ---
$DumpRootFull = [System.IO.Path]::GetFullPath($DumpRoot)
if (-not (Test-Path -LiteralPath $DumpRootFull)) {
    throw "Каталог не найден: $DumpRootFull"
}

if ($RepairExtensionFormsOnly) {
    Repair-ExtensionManagedFormXmlForFileLoad -DumpRootFull $DumpRootFull
    return
}

$null = Repair-ExtensionConfigurationRootObjectBelonging -DumpRootFull $DumpRootFull -ExtensionRootName $script:ExtensionRootName -AsConfigurationExtension:$AsConfigurationExtension

if ($RepairDocumentRegisterRecordsOnly) {
    $refOnly = ''
    if (-not [string]::IsNullOrWhiteSpace($ReferenceConfigurationRoot)) {
        $c = [System.IO.Path]::GetFullPath($ReferenceConfigurationRoot)
        if (Test-Path -LiteralPath $c) { $refOnly = $c }
    }
    $mainOnly = ''
    if (-not [string]::IsNullOrWhiteSpace($MainConfigurationReferenceRoot)) {
        $cm = [System.IO.Path]::GetFullPath($MainConfigurationReferenceRoot.Trim())
        if (Test-Path -LiteralPath $cm) { $mainOnly = $cm }
    }
    if ([string]::IsNullOrWhiteSpace($refOnly) -and -not [string]::IsNullOrWhiteSpace($mainOnly)) {
        $refOnly = $mainOnly
        $mainOnly = ''
    }
    if ([string]::IsNullOrWhiteSpace($refOnly)) {
        Write-Warning 'RepairDocumentRegisterRecordsOnly: эталон не найден (ReferenceConfigurationRoot / MainConfigurationReferenceRoot).'
        return
    }
    $n = Repair-DocumentRegisterRecordsFromReference -DumpRootFull $DumpRootFull -ReferenceRootFull $refOnly -AdditionalReferenceRootFull $mainOnly
    Write-Host "RegisterRecords: обновлено документов: $n. Корень: $DumpRootFull"
    return
}

if ($DependencyStubsOnly) {
    $EnsureDependencyStubs = $true
}

# После каскада заглушек: пути XML уже в SeenPaths — не делаем лишний Get-ChildItem для дескрипторов.
$xmlPathsForDescriptorScan = @()

if ($EnsureDependencyStubs) {
    $resolvedRefRootForStubs = ''
    if (-not [string]::IsNullOrWhiteSpace($ReferenceConfigurationRoot)) {
        $candRef = [System.IO.Path]::GetFullPath($ReferenceConfigurationRoot)
        if (Test-Path -LiteralPath $candRef) {
            $resolvedRefRootForStubs = $candRef
        }
        else {
            Write-Warning "ReferenceConfigurationRoot не найден — табличные части в заглушках Document не копируются: $candRef"
        }
    }
    $resolvedMainCfgForStubs = ''
    if (-not [string]::IsNullOrWhiteSpace($MainConfigurationReferenceRoot)) {
        $cm = [System.IO.Path]::GetFullPath($MainConfigurationReferenceRoot.Trim())
        if (Test-Path -LiteralPath $cm) { $resolvedMainCfgForStubs = $cm }
    }
    else {
        $extLeafStubs = Split-Path -Leaf $DumpRootFull
        $extRootStubs = $script:ExtensionRootName
        $isExtStubLeaf = (-not [string]::IsNullOrWhiteSpace($extRootStubs) -and $extLeafStubs -eq $extRootStubs)
        if ($isExtStubLeaf -or $AsConfigurationExtension) {
            $parStubs = Split-Path -Parent $DumpRootFull
            $sibMain = [System.IO.Path]::Combine($parStubs, $script:MainConfigRootName)
            if (Test-Path -LiteralPath $sibMain) {
                $resolvedMainCfgForStubs = [System.IO.Path]::GetFullPath($sibMain)
            }
        }
    }
    $script:StubMainConfigurationReferenceRoot = $resolvedMainCfgForStubs
    $repairRefPrimary = $resolvedRefRootForStubs
    if ([string]::IsNullOrWhiteSpace($repairRefPrimary) -and -not [string]::IsNullOrWhiteSpace($resolvedMainCfgForStubs)) {
        $repairRefPrimary = $resolvedMainCfgForStubs
    }
    $repairRefAdditional = ''
    if (-not [string]::IsNullOrWhiteSpace($resolvedMainCfgForStubs) -and $resolvedMainCfgForStubs -cne $repairRefPrimary) {
        $repairRefAdditional = $resolvedMainCfgForStubs
    }
    if ($EnsureDependencyStubs -and -not [string]::IsNullOrWhiteSpace($repairRefPrimary)) {
        # Версия только если её передали явно. Иначе Normalize сам вывел штамп для новых заглушек,
        # а копия регистра из эталона должна остаться байт в байт.
        $registerCopyFormat = ''
        if ($PSBoundParameters.ContainsKey('DumpFormatVersion') -and -not [string]::IsNullOrWhiteSpace($script:DumpFormatVersion)) {
            $registerCopyFormat = $script:DumpFormatVersion
        }
        Repair-SyntheticRegisterMetadataFromReference -DumpRootFull $DumpRootFull -ReferenceRootFull $repairRefPrimary -AdditionalReferenceRootFull $repairRefAdditional -TargetDumpFormatVersion $registerCopyFormat
    }
    $stubScanPy = Join-Path $PSScriptRoot 'stub_dependency_scan.py'
    if (-not (Test-Path -LiteralPath $stubScanPy)) {
        throw "Не найден скрипт сканирования заглушек: $stubScanPy"
    }
    $pyResolvedForStub = Resolve-ConfigDumpPythonExe -Preferred $PythonPath
    $totalStubObjectsAdded = 0
    $cascadeStoppedAt = 0
    $stubHaystackSb = [System.Text.StringBuilder]::new()
    $stubRefTable = @{}
    $stubEnumToValues = @{}
    $stubSeenPaths = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    for ($cascadeRound = 1; $cascadeRound -le $DependencyStubCascadeMaxRounds; $cascadeRound++) {
        # Новые Document.xml на диске — сбросить кэш карты «ТЧ|колонка» → Catalog (иначе лишние проходы по всем документам).
        $script:StubTsColMapKey = $null
        $script:StubTsColMapValue = $null
        Add-IncomingXmlFilesToStubDependencyScanState -DumpRootFull $DumpRootFull -HaystackSb $stubHaystackSb -RefTable $stubRefTable -EnumToValuesAccum $stubEnumToValues -SeenPaths $stubSeenPaths -PythonExe $pyResolvedForStub -StubScanScriptPath $stubScanPy
        $script:DependencyStubFragmentScanText = $stubHaystackSb.ToString()
        $sortedRequired = @($stubRefTable.Keys) | ForEach-Object {
            $p = $_ -split '\|', 2
            [pscustomobject]@{
                Key  = $_
                Rank = (Get-DependencyStubTypeCreationRank -MdTag $p[0])
                Tie  = $p[1]
            }
        } | Sort-Object Rank, Tie | ForEach-Object { $_.Key }
        $roundAdded = 0
        foreach ($key in $sortedRequired) {
            $parts = $key -split '\|', 2
            $mdTag = $parts[0]
            $objName = $parts[1]
            if (Test-MetadataObjectPresentInDump -DumpRootFull $DumpRootFull -MdTag $mdTag -ObjName $objName) {
                continue
            }
            if (Write-SyntheticMetadataStub -DumpRootFull $DumpRootFull -MdTag $mdTag -ObjName $objName -ReferenceConfigurationRoot $resolvedRefRootForStubs -MainConfigurationReferenceRoot $resolvedMainCfgForStubs) {
                $roundAdded++
                $totalStubObjectsAdded++
            }
        }
        $cascadeStoppedAt = $cascadeRound
        if ($roundAdded -eq 0) {
            break
        }
        Write-Host "Зависимости: каскад заглушек раунд $cascadeRound/$DependencyStubCascadeMaxRounds, добавлено объектов: $roundAdded" -ForegroundColor DarkCyan
    }
    # Таблица ссылок и EnumValue уже накоплены при чтении XML в каскаде — без повторного чтения всей выгрузки.
    $mergedFinalScan = [pscustomobject]@{
        EnumToValues     = $stubEnumToValues
        MetadataRefTable = $stubRefTable
    }
    $xmlPathsForDescriptorScan = @($stubSeenPaths | Sort-Object)
    $enumValAdded = Add-PredefinedEnumValuesToDump -DumpRootFull $DumpRootFull -EnumToValues $mergedFinalScan.EnumToValues
    Write-Host "Зависимости (синтетические заглушки): всего добавлено объектов: $totalStubObjectsAdded (каскад остановлен на раунде $cascadeStoppedAt из $DependencyStubCascadeMaxRounds)." -ForegroundColor Cyan
    if ($enumValAdded -gt 0) {
        Write-Host "Зависимости: добавлено предопределённых значений перечислений (EnumValue): $enumValAdded (по ссылкам Enum.<Имя>.EnumValue.<Значение> во фрагменте)." -ForegroundColor Cyan
    }
    $requiredFinal = @($mergedFinalScan.MetadataRefTable.Keys)
    $stillMissing = [System.Collections.ArrayList]::new()
    foreach ($key in @($requiredFinal)) {
        $parts = $key -split '\|', 2
        if (-not (Test-MetadataObjectPresentInDump -DumpRootFull $DumpRootFull -MdTag $parts[0] -ObjName $parts[1])) {
            $null = $stillMissing.Add("$($parts[0]).$($parts[1])")
        }
    }
    if ($stillMissing.Count -gt 0) {
        foreach ($s in ($stillMissing | Sort-Object -Unique)) {
            Write-Warning "После заглушек объект по-прежнему отсутствует: $s"
        }
    }
    $script:StubMainConfigurationReferenceRoot = ''
    $extDumpLeaf = Split-Path -Leaf $DumpRootFull
    $extRootLeaf = $script:ExtensionRootName
    $isExtDumpLeaf = (-not [string]::IsNullOrWhiteSpace($extRootLeaf) -and $extDumpLeaf -eq $extRootLeaf)
    if (($isExtDumpLeaf -or $AsConfigurationExtension) -and -not $SkipRepairExtensionFormsForFileLoad) {
        Repair-ExtensionManagedFormXmlForFileLoad -DumpRootFull $DumpRootFull
    }
    if (-not [string]::IsNullOrWhiteSpace($repairRefPrimary)) {
        $rrPatched = Repair-DocumentRegisterRecordsFromReference -DumpRootFull $DumpRootFull -ReferenceRootFull $repairRefPrimary -AdditionalReferenceRootFull $repairRefAdditional
        if ($rrPatched -gt 0) {
            Write-Host "RegisterRecords документов: восстановлено связей в $rrPatched документах (эталон)." -ForegroundColor DarkCyan
        }
    }
    if ($DependencyStubsOnly) {
        Invoke-RepairExtensionAdoptedTypesIfApplicable -DumpRootFull $DumpRootFull -MainConfigurationReferenceRootParam $MainConfigurationReferenceRoot -AsConfigurationExtension:$AsConfigurationExtension -SkipRepairExtensionAdoptedTypesFromMain:$SkipRepairExtensionAdoptedTypesFromMain
        # ChildObjects корня — только по реально присутствующим файлам (изменённые + заглушки).
        # Без этого полный Configuration.xml источника оставляет в ChildObjects тысячи
        # объектов без файлов: конфигуратор падает «Файл объекта не существует», а Load
        # затем ругается «Неизвестный объект метаданных - <Тип>.<Имя>.Dimension.<…>».
        $cfgRebuilt = Rebuild-ConfigurationChildObjectsFromDisk -DumpRootFull $DumpRootFull
        if ($cfgRebuilt -gt 0) {
            Write-Host "DependencyStubsOnly: ChildObjects в Configuration.xml пересобран по файлам на диске, изменено строк: $cfgRebuilt." -ForegroundColor DarkCyan
        }
        Write-Host "DependencyStubsOnly: синтетические заглушки обновлены; перенос не выполнялся." -ForegroundColor Cyan
        return
    }
}

Invoke-RepairExtensionAdoptedTypesIfApplicable -DumpRootFull $DumpRootFull -MainConfigurationReferenceRootParam $MainConfigurationReferenceRoot -AsConfigurationExtension:$AsConfigurationExtension -SkipRepairExtensionAdoptedTypesFromMain:$SkipRepairExtensionAdoptedTypesFromMain

# @(...) — иначе при одном дескрипторе ToArray() «схлопывается» до одного объекта без .Count в StrictMode.
$resolved = @(if ($null -ne $xmlPathsForDescriptorScan -and $xmlPathsForDescriptorScan.Length -gt 0) {
    Get-ResolvedDescriptorList -DumpRootFull $DumpRootFull -XmlFullPaths $xmlPathsForDescriptorScan
}
else {
    Get-ResolvedDescriptorList -DumpRootFull $DumpRootFull
})

if (-not $SkipMove) {
    foreach ($desc in ($resolved | Sort-Object { $_.MainFile.FullName.Length } -Descending)) {
        $plan = Resolve-MovePlan -Desc $desc -DumpRootFull $DumpRootFull
        if ($plan.Mode -eq 'Keep') {
            Write-Verbose "Иерархическая подсистема без переноса: $($desc.MainFile.FullName)"
            continue
        }
        $main = [System.IO.Path]::GetFullPath($desc.MainFile.FullName)
        $tx = [System.IO.Path]::GetFullPath($plan.TargetXml)
        $ts = [System.IO.Path]::GetFullPath($plan.TargetSub)
        $alreadyOk = $false
        if ($plan.Mode -eq 'Nested') {
            $alreadyOk = $false
        }
        else {
            $subPath = [System.IO.Path]::Combine($plan.ParentDir, $desc.Name)
            $xmlOk = ($main -eq $tx)
            $subExists = Test-Path -LiteralPath $subPath
            $subOk = (-not $subExists) -or ([System.IO.Path]::GetFullPath($subPath) -eq $ts)
            $alreadyOk = $xmlOk -and $subOk
        }

        if ($alreadyOk) {
            Write-Verbose "Уже на месте: $($desc.FolderName)\$($desc.Name)"
            continue
        }
        Move-ObjectBundle -Plan $plan -Desc $desc
    }
}

# Список объектов для Configuration.xml (порядок как в типовой выгрузке)
$childLines = [System.Collections.Generic.List[string]]::new()
$sorted = $resolved | Sort-Object `
    { Get-FolderOrderIndex $_.FolderName }, `
    FolderName, `
    Name

$hasRussianLanguage = $false
foreach ($d in $sorted) {
    # Вложенные подсистемы — не элементы ChildObjects корня Configuration.
    if ($d.MdType -eq 'Subsystem' -and (Test-IsHierarchicalSubsystemXmlPath -DumpRootFull $DumpRootFull -XmlFullPath $d.MainFile.FullName)) {
        continue
    }
    $xmlPath = [System.IO.Path]::Combine($DumpRootFull, $d.FolderName, "$($d.Name).xml")
    if (-not (Test-Path -LiteralPath $xmlPath)) {
        Write-Warning "После нормализации не найден $xmlPath (объект $($d.MdType).$($d.Name))"
    }
    if ($d.MdType -eq 'Language' -and $d.Name -eq 'Русский') { $hasRussianLanguage = $true }
    $tag = [System.Security.SecurityElement]::Escape($d.ChildTag)
    $nm = [System.Security.SecurityElement]::Escape($d.Name)
    $childLines.Add("`t`t`t<$tag>$nm</$tag>") | Out-Null
}

$defaultLangLine = if ($hasRussianLanguage) {
    "`t`t`t<DefaultLanguage>Language.Русский</DefaultLanguage>"
}
else {
    "`t`t`t<DefaultLanguage/>"
}

$newCfgUuid = [guid]::NewGuid().ToString()
$contained = @()
1..7 | ForEach-Object { $contained += [guid]::NewGuid().ToString() }

$childXml = ($childLines -join "`r`n").TrimEnd()
if ([string]::IsNullOrWhiteSpace($childXml)) {
    $childXml = ''
}

$dumpLeafName = Split-Path -Leaf $DumpRootFull
$isExtensionDump = $AsConfigurationExtension -or (
    -not [string]::IsNullOrWhiteSpace($script:ExtensionRootName) -and $dumpLeafName -eq $script:ExtensionRootName
)
$extObjectBelongingLine = if ($isExtensionDump) {
    "`t`t`t<ObjectBelonging>Adopted</ObjectBelonging>`r`n"
}
else {
    ''
}
$extPurposeAndMappingLines = if ($isExtensionDump) {
    "`t`t`t<ConfigurationExtensionPurpose>Customization</ConfigurationExtensionPurpose>`r`n`t`t`t<KeepMappingToExtendedConfigurationObjectsByIDs>true</KeepMappingToExtendedConfigurationObjectsByIDs>`r`n"
}
else {
    ''
}

$cfgPath = [System.IO.Path]::Combine($DumpRootFull, 'Configuration.xml')
$preservedExtensionRoot = $false
$presExtUuid = $null
$presExtInternalInfo = $null
$presExtProperties = $null

if ($isExtensionDump -and -not $ForceNewConfigurationIdentity -and (Test-Path -LiteralPath $cfgPath)) {
    try {
        $encUtf8 = New-Object System.Text.UTF8Encoding $false
        $rawExistingCfg = [System.IO.File]::ReadAllText($cfgPath, $encUtf8)
        if ($rawExistingCfg -match '(?s)<Configuration\s+uuid="([^"]+)"') {
            $presExtUuid = $Matches[1].Trim()
        }
        if ($rawExistingCfg -match '(?s)<InternalInfo>.*?</InternalInfo>') {
            $presExtInternalInfo = $Matches[0]
        }
        if ($rawExistingCfg -match '(?s)<Properties>.*?</Properties>') {
            $presExtProperties = $Matches[0]
        }
        if ($presExtUuid -and $presExtInternalInfo -and $presExtProperties) {
            $preservedExtensionRoot = $true
        }
    }
    catch {
        Write-Warning "Preserve extension Configuration.xml: read/parse failed ($cfgPath): $_"
    }
}

$metaObjectOpen = (Get-MetaDataObjectFileHeader).TrimEnd()

# Свойства корня Configuration — по профилю целевого формата (эталон пустой ИБ).
$cfgFmt = $script:DumpFormatVersion
$fmtProfile = if ($script:FormatProfile) { $script:FormatProfile } else { Get-ConfigDumpFormatProfileDefaults -DumpFormatVersion $cfgFmt }
$lineDefaultReportAppearance = ''
if (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $cfgFmt -PropertyName 'DefaultReportAppearanceTemplate') {
    $lineDefaultReportAppearance = "`t`t`t<DefaultReportAppearanceTemplate/>`r`n"
}
$lineAllowedIncomingShare = ''
if (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $cfgFmt -PropertyName 'AllowedIncomingShareRequestTypes') {
    $lineAllowedIncomingShare = "`t`t`t<AllowedIncomingShareRequestTypes/>`r`n"
}
$lineDatabaseTablespaces = ''
if (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $cfgFmt -PropertyName 'DatabaseTablespacesUseMode') {
    $dbMode = [System.Security.SecurityElement]::Escape([string]$fmtProfile.DatabaseTablespacesUseMode)
    $lineDatabaseTablespaces = "`t`t`t<DatabaseTablespacesUseMode>$dbMode</DatabaseTablespacesUseMode>`r`n"
}
$extCompatMode = [System.Security.SecurityElement]::Escape([string]$fmtProfile.ConfigurationExtensionCompatibilityMode)
$interfaceCompatMode = [System.Security.SecurityElement]::Escape([string]$fmtProfile.InterfaceCompatibilityMode)
$modalityUseMode = [System.Security.SecurityElement]::Escape([string]$fmtProfile.ModalityUseMode)
$syncCallUseMode = [System.Security.SecurityElement]::Escape([string]$fmtProfile.SynchronousPlatformExtensionAndAddInCallUseMode)
$compatModeEsc = [System.Security.SecurityElement]::Escape($CompatibilityMode)

if ($preservedExtensionRoot) {
    Write-Host 'Configuration.xml: preserve extension root (uuid, InternalInfo, Properties); refresh ChildObjects only.'
    $cfgXml = $metaObjectOpen + "`r`n" + "`t<Configuration uuid=""$presExtUuid"">`r`n" + $presExtInternalInfo + "`r`n" + $presExtProperties + "`r`n" + "`t`t<ChildObjects>`r`n" + $childXml + "`r`n" + "`t`t</ChildObjects>`r`n" + "`t</Configuration>`r`n" + '</MetaDataObject>' + "`r`n"
    $cfgXml = Convert-ConfigDumpXmlToFormatVersion -XmlText $cfgXml -DumpFormatVersion $cfgFmt
}
else {
    if ($isExtensionDump -and -not $ForceNewConfigurationIdentity -and (Test-Path -LiteralPath $cfgPath)) {
        Write-Warning "Extension dump: existing Configuration.xml not fully parsed (uuid/InternalInfo/Properties); generating new root (ConfigName=$ConfigName)."
    }
    $cfgXml = @"
$metaObjectOpen
	<Configuration uuid="$newCfgUuid">
		<InternalInfo>
			<xr:ContainedObject>
				<xr:ClassId>9cd510cd-abfc-11d4-9434-004095e12fc7</xr:ClassId>
				<xr:ObjectId>$($contained[0])</xr:ObjectId>
			</xr:ContainedObject>
			<xr:ContainedObject>
				<xr:ClassId>9fcd25a0-4822-11d4-9414-008048da11f9</xr:ClassId>
				<xr:ObjectId>$($contained[1])</xr:ObjectId>
			</xr:ContainedObject>
			<xr:ContainedObject>
				<xr:ClassId>e3687481-0a87-462c-a166-9f34594f9bba</xr:ClassId>
				<xr:ObjectId>$($contained[2])</xr:ObjectId>
			</xr:ContainedObject>
			<xr:ContainedObject>
				<xr:ClassId>9de14907-ec23-4a07-96f0-85521cb6b53b</xr:ClassId>
				<xr:ObjectId>$($contained[3])</xr:ObjectId>
			</xr:ContainedObject>
			<xr:ContainedObject>
				<xr:ClassId>51f2d5d8-ea4d-4064-8892-82951750031e</xr:ClassId>
				<xr:ObjectId>$($contained[4])</xr:ObjectId>
			</xr:ContainedObject>
			<xr:ContainedObject>
				<xr:ClassId>e68182ea-4237-4383-967f-90c1e3370bc7</xr:ClassId>
				<xr:ObjectId>$($contained[5])</xr:ObjectId>
			</xr:ContainedObject>
			<xr:ContainedObject>
				<xr:ClassId>fb282519-d103-4dd3-bc12-cb271d631dfc</xr:ClassId>
				<xr:ObjectId>$($contained[6])</xr:ObjectId>
			</xr:ContainedObject>
		</InternalInfo>
		<Properties>
$extObjectBelongingLine			<Name>$([System.Security.SecurityElement]::Escape($ConfigName))</Name>
			<Synonym>
				<v8:item>
					<v8:lang>ru</v8:lang>
					<v8:content>$([System.Security.SecurityElement]::Escape($ConfigSynonym))</v8:content>
				</v8:item>
			</Synonym>
			<Comment/>
$extPurposeAndMappingLines			<NamePrefix/>
			<ConfigurationExtensionCompatibilityMode>$extCompatMode</ConfigurationExtensionCompatibilityMode>
			<DefaultRunMode>ManagedApplication</DefaultRunMode>
			<UsePurposes>
				<v8:Value xsi:type="app:ApplicationUsePurpose">PlatformApplication</v8:Value>
			</UsePurposes>
			<ScriptVariant>Russian</ScriptVariant>
			<DefaultRoles/>
			<Vendor/>
			<Version/>
			<UpdateCatalogAddress/>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<UseManagedFormInOrdinaryApplication>true</UseManagedFormInOrdinaryApplication>
			<UseOrdinaryFormInManagedApplication>true</UseOrdinaryFormInManagedApplication>
			<AdditionalFullTextSearchDictionaries/>
			<CommonSettingsStorage/>
			<ReportsUserSettingsStorage/>
			<ReportsVariantsStorage/>
			<FormDataSettingsStorage/>
			<DynamicListsUserSettingsStorage/>
			<URLExternalDataStorage/>
			<Content/>
			<DefaultReportForm/>
			<DefaultReportVariantForm/>
			<DefaultReportSettingsForm/>
$lineDefaultReportAppearance			<DefaultDynamicListSettingsForm/>
			<DefaultSearchForm/>
			<DefaultDataHistoryChangeHistoryForm/>
			<DefaultDataHistoryVersionDataForm/>
			<DefaultDataHistoryVersionDifferencesForm/>
			<DefaultCollaborationSystemUsersChoiceForm/>
			<RequiredMobileApplicationPermissions/>
$(Get-ConfigDumpFormatUsedMobileApplicationFunctionalitiesXml -DumpFormatVersion $cfgFmt)
			<StandaloneConfigurationRestrictionRoles/>
			<MobileApplicationURLs/>
$lineAllowedIncomingShare			<MainClientApplicationWindowMode>Normal</MainClientApplicationWindowMode>
			<DefaultInterface/>
			<DefaultStyle/>
$defaultLangLine
			<BriefInformation/>
			<DetailedInformation/>
			<Copyright/>
			<VendorInformationAddress/>
			<ConfigurationInformationAddress/>
			<DataLockControlMode>Managed</DataLockControlMode>
			<ObjectAutonumerationMode>NotAutoFree</ObjectAutonumerationMode>
			<ModalityUseMode>$modalityUseMode</ModalityUseMode>
			<SynchronousPlatformExtensionAndAddInCallUseMode>$syncCallUseMode</SynchronousPlatformExtensionAndAddInCallUseMode>
			<InterfaceCompatibilityMode>$interfaceCompatMode</InterfaceCompatibilityMode>
$lineDatabaseTablespaces			<CompatibilityMode>$compatModeEsc</CompatibilityMode>
			<DefaultConstantsForm/>
		</Properties>
		<ChildObjects>
$childXml
		</ChildObjects>
	</Configuration>
</MetaDataObject>
"@
}

if ($WhatIfPreference) {
    Write-Host "WhatIf: объекты: $(($resolved | ForEach-Object { "$($_.MdType).$($_.Name)" }) -join ', ')"
    Write-Host "WhatIf: Configuration.xml -> $cfgPath"
}
if ($PSCmdlet.ShouldProcess($cfgPath, 'Записать Configuration.xml')) {
    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    [System.IO.File]::WriteAllText($cfgPath, $cfgXml, $utf8Bom)
}

Write-Host "Готово. Объектов: $($resolved.Length). Корень: $DumpRootFull"
