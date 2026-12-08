# Корневой модуль: подключает библиотеки через dot-source (PS 5.1 экспортирует их как команды родителя).

Set-StrictMode -Version Latest

# UTF-8 в консоль и в перенаправленный stdout (иначе UI читает OEM как UTF-8).
$script:ConfigDumpUtf8NoBom = New-Object System.Text.UTF8Encoding $false
$OutputEncoding = $script:ConfigDumpUtf8NoBom
try {
    [Console]::OutputEncoding = $script:ConfigDumpUtf8NoBom
}
catch { }
$env:PYTHONUTF8 = '1'
$env:PYTHONIOENCODING = 'utf-8'

$script:ConfigDumpScriptsRoot = [System.IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot -ChildPath '..\..'))

function Get-ConfigDumpScriptsRoot {
    [CmdletBinding()]
    param()
    return $script:ConfigDumpScriptsRoot
}

function Get-ConfigDumpPowerShellLibRoot {
    [CmdletBinding()]
    param()
    return $PSScriptRoot
}

$libraryFiles = @(
    'ConfigDump.Defaults.ps1'
    'ConfigDump.RepairExtension.ps1'
    'ConfigDump.Settings.ps1'
    'ConfigDump.ProcessHost.ps1'
    'ConfigDump.Sync.ps1'
    'ConfigDump.Load.ps1'
    'ConfigDump.Commands.ps1'
)
foreach ($name in $libraryFiles) {
    $path = Join-Path -Path $PSScriptRoot -ChildPath $name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Не найден модуль: $path"
    }
    . $path
}

Export-ModuleMember -Function *
