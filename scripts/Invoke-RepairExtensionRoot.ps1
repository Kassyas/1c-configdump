# CLI: дописать обязательные теги корня расширения в Configuration.xml.
# Реализация — ConfigDump.RepairExtension (не путать с dot-source Repair-ExtensionConfigurationRoot.ps1).
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DumpRoot,

    [switch] $Quiet
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$moduleManifest = Join-Path -Path $PSScriptRoot -ChildPath 'lib\powershell\ConfigDump.psd1'
Import-Module -Name $moduleManifest -Force

$dumpFull = [System.IO.Path]::GetFullPath($DumpRoot)
# CLI всегда чинит корень расширения (имя папки может быть любым).
$changed = Repair-ExtensionConfigurationRootObjectBelonging -DumpRootFull $dumpFull -AsConfigurationExtension -Quiet:$Quiet
if ($changed) {
    exit 0
}
exit 0
