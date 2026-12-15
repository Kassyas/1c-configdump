# Обёртка над python configdump.sync (точка входа scripts\sync_configdump.py).

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:ScriptsRoot = [System.IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot -ChildPath '..\..'))

function Resolve-ConfigDumpSyncRepoRoot {
    [CmdletBinding()]
    param(
        [string] $RepoRoot,
        [Parameter(Mandatory = $true)]
        [string] $MainConfigRootName
    )
    if (-not [string]::IsNullOrWhiteSpace($RepoRoot)) {
        return (Resolve-Path -LiteralPath $RepoRoot).Path
    }
    $candidate = (Resolve-Path -LiteralPath (Join-Path -Path $script:ScriptsRoot -ChildPath '..')).Path
    $gitDir = Join-Path -Path $candidate -ChildPath '.git'
    $mainDir = Join-Path -Path $candidate -ChildPath $MainConfigRootName
    if ((Test-Path -LiteralPath $gitDir) -and (Test-Path -LiteralPath $mainDir -PathType Container)) {
        return $candidate
    }
    throw ("Укажите -RepoRoot: корень git-репозитория с выгрузкой (нужны .git и каталог «{0}»)." -f $MainConfigRootName)
}

function Invoke-SyncConfigDump {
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

    try {
        if ($PSVersionTable.PSVersion.Major -le 5) {
            [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        }
        $OutputEncoding = [System.Text.Encoding]::UTF8
    }
    catch { }

    $env:PYTHONUTF8 = '1'

    $pyScript = Join-Path -Path $script:ScriptsRoot -ChildPath 'sync_configdump.py'
    if (-not (Test-Path -LiteralPath $pyScript)) {
        throw "Не найден $pyScript"
    }

    if ([string]::IsNullOrWhiteSpace($DestRoot)) {
        throw "Укажите -DestRoot: каталог назначения (внутри появятся каталоги основной КФ и расширения)."
    }
    if ([string]::IsNullOrWhiteSpace($MainConfigRootName)) {
        $MainConfigRootName = Get-ConfigDumpDefaultMainConfigRootName
    }
    else {
        $MainConfigRootName = $MainConfigRootName.Trim()
    }
    # Явная пустая строка → без расширения; опущенный параметр → дефолт «Расширение».
    if (-not $PSBoundParameters.ContainsKey('ExtensionRootName')) {
        $ExtensionRootName = Get-ConfigDumpDefaultExtensionRootName
    }
    else {
        $ExtensionRootName = if ($null -eq $ExtensionRootName) { '' } else { $ExtensionRootName.Trim() }
    }
    foreach ($pair in @(
            @{ Name = 'MainConfigRootName'; Value = $MainConfigRootName; AllowEmpty = $false }
            @{ Name = 'ExtensionRootName'; Value = $ExtensionRootName; AllowEmpty = $true }
        )) {
        $v = $pair.Value
        if ([string]::IsNullOrWhiteSpace($v)) {
            if (-not $pair.AllowEmpty) { throw ("{0}: пустое имя корня." -f $pair.Name) }
            continue
        }
        if ($v -eq '.' -or $v -eq '..' -or $v -match '[\\/:*?"<>|]') {
            throw ("{0}: недопустимое имя «{1}» (одно имя каталога, без .. / \\)." -f $pair.Name, $v)
        }
    }

    $RepoRoot = Resolve-ConfigDumpSyncRepoRoot -RepoRoot $RepoRoot -MainConfigRootName $MainConfigRootName

    $modeArg = if ($Mode -eq 'FullTree') { 'full_tree' } else { 'incremental' }
    $sourceArg = if ($Source -eq 'WorkingTree') { 'working-tree' } else { 'commit' }

    # PS 5.1: пустые элементы @argList отбрасываются при вызове & exe @args —
    # поэтому --extension-root и пустое значение должны быть одним токеном.
    $argList = @(
        $pyScript
        '--mode', $modeArg
        '--repo', $RepoRoot
        '--dest', $DestRoot
        '--commit', $Commit
        '--source', $sourceArg
        '--batch-size', ([string]$BatchSize)
        ('--main-root={0}' -f $MainConfigRootName)
        ('--extension-root={0}' -f $ExtensionRootName)
    )
    if ($NoPullDeps) {
        $argList += '--no-pull-deps'
    }
    if ($DepsGitFallback) {
        $argList += '--deps-git-fallback'
    }
    if ($NoStripFormCommands) {
        $argList += '--no-strip-form-commands'
    }
    if ($NoSyncManifest) {
        $argList += '--no-sync-manifest'
    }
    if ($NoClear) {
        $argList += '--no-clear'
    }

    $modeHuman = if ($Mode -eq 'FullTree') { 'полное дерево' } else { 'инкрементно' }
    $sourceHuman = if ($Source -eq 'WorkingTree') { 'рабочая копия (незафиксированное)' } else { 'коммит' }

    Write-Host "Интерпретатор Python: $Python" -ForegroundColor DarkGray
    Write-Host "Репозиторий:          $RepoRoot" -ForegroundColor Cyan
    Write-Host "Назначение:           $DestRoot" -ForegroundColor Cyan
    Write-Host ("Корни:                основная «{0}»; расширение «{1}»" -f $MainConfigRootName, $(if ($ExtensionRootName) { $ExtensionRootName } else { '(нет)' })) -ForegroundColor DarkGray
    Write-Host "Режим:                $modeHuman; источник: $sourceHuman; коммит: $Commit" -ForegroundColor Cyan

    & $Python @argList
    return $LASTEXITCODE
}
