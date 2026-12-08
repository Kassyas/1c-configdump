<#
.SYNOPSIS
    Копирует выгрузку 1С в каталог назначения: полные деревья из коммита или объекты, затронутые изменениями.

.DESCRIPTION
    Точка входа CLI. Реализация: ConfigDump.Sync / python configdump.sync.
    Обязателен -DestRoot. -RepoRoot обязателен, если toolkit не лежит внутри репозитория выгрузки.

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

    [Parameter(Mandatory = $true)]
    [string] $DestRoot,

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

    [Parameter(Mandatory = $false)]
    [string] $Python = 'python'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$moduleManifest = Join-Path -Path $PSScriptRoot -ChildPath 'lib\powershell\ConfigDump.psd1'
Import-Module -Name $moduleManifest -Force

if ([string]::IsNullOrWhiteSpace($MainConfigRootName)) {
    $MainConfigRootName = Get-ConfigDumpDefaultMainConfigRootName
}
if (-not $PSBoundParameters.ContainsKey('ExtensionRootName')) {
    $ExtensionRootName = Get-ConfigDumpDefaultExtensionRootName
}

$splat = @{}
foreach ($key in @($PSBoundParameters.Keys)) {
    $splat[$key] = $PSBoundParameters[$key]
}
$splat['MainConfigRootName'] = $MainConfigRootName
$splat['ExtensionRootName'] = $ExtensionRootName

$code = Invoke-SyncConfigDump @splat
if ($null -eq $code) { $code = 0 }
exit $code
