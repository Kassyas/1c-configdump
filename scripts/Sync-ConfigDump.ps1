<#
.SYNOPSIS
    Копирует выгрузку 1С в каталог назначения: полные деревья из коммита или объекты, затронутые изменениями.

.DESCRIPTION
    Точка входа CLI. Реализация: ConfigDump.Sync / python configdump.sync.
    -DestRoot можно не указывать, если он задан в scripts\lib\ui\user.settings.json.
    -RepoRoot обязателен, если toolkit не лежит внутри репозитория выгрузки (или не указан в settings).

.PARAMETER Mode
    Incremental | FullTree

.PARAMETER Source
    Commit — снимок репозитория. WorkingTree — незафиксированные изменения относительно HEAD.

.PARAMETER MainConfigRootName
    Имя корневого каталога основной выгрузки (по умолчанию Конфигурация).

.PARAMETER ExtensionRootName
    Имя корневого каталога расширения (по умолчанию Расширение). Пустая строка — только основная КФ.

.EXAMPLE
    .\Sync-ConfigDump.ps1 -RepoRoot "C:\repos\MyConfigDump" -DestRoot "D:\Work\ConfigDumpOut"

.EXAMPLE
    .\Sync-ConfigDump.ps1 -Source WorkingTree -RepoRoot "C:\repos\MyConfigDump" -DestRoot "D:\Work\ConfigDumpOut"

.EXAMPLE
    .\Sync-ConfigDump.ps1 -Mode FullTree -RepoRoot "C:\repos\MyConfigDump" -DestRoot "D:\Work\ConfigDumpOut" `
        -MainConfigRootName "MainCfg" -ExtensionRootName "MyExtension"
#>
[CmdletBinding()]
param(
    [ValidateSet('Incremental', 'FullTree')]
    [string] $Mode = 'Incremental',

    [Parameter(Mandatory = $false)]
    [string] $RepoRoot = '',

    [Parameter(Mandatory = $false)]
    [string] $DestRoot = '',

    [Parameter(Mandatory = $false)]
    [string] $Commit = 'HEAD',

    [ValidateSet('Commit', 'WorkingTree')]
    [string] $Source = 'Commit',

    [Parameter(Mandatory = $false)]
    [int] $BatchSize = 40,

    [Parameter(Mandatory = $false)]
    [string] $MainConfigRootName = '',

    [Parameter(Mandatory = $false)]
    [AllowEmptyString()]
    [string] $ExtensionRootName = '',

    [switch] $NoPullDeps,

    [switch] $DepsGitFallback,

    [switch] $NoStripFormCommands,

    [switch] $NoSyncManifest,

    [switch] $NoClear,

    [Parameter(Mandatory = $false)]
    [string] $Python = 'python'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$moduleManifest = Join-Path -Path $PSScriptRoot -ChildPath 'lib\powershell\ConfigDump.psd1'
Import-Module -Name $moduleManifest -Force

# Незаданные параметры заполняем из user.settings.json (fallback; явные параметры приоритетнее).
$splat = Merge-ConfigDumpSettingsIntoBoundParameters -BoundParameters $PSBoundParameters -SettingNames @(
    'RepoRoot', 'DestRoot', 'Commit', 'Source', 'Mode', 'BatchSize', 'Python',
    'MainConfigRootName', 'ExtensionRootName'
) -AllowEmptySettings @('ExtensionRootName') `
    -PathSettingNames @('RepoRoot', 'DestRoot')
# Относительные CLI DestRoot/RepoRoot остаются от cwd; из JSON уже якорятся в Merge.

if ([string]::IsNullOrWhiteSpace([string]$splat['MainConfigRootName'])) {
    $splat['MainConfigRootName'] = Get-ConfigDumpDefaultMainConfigRootName
}
if (-not $splat.ContainsKey('ExtensionRootName')) {
    $splat['ExtensionRootName'] = Get-ConfigDumpDefaultExtensionRootName
}

$code = Invoke-SyncConfigDump @splat
if ($null -eq $code) { $code = 0 }
exit $code
