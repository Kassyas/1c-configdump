<#
.SYNOPSIS
    Запуск окна Config Dump: сразу отдаёт консоль, UI в отдельном STA-процессе.

.DESCRIPTION
    Из интерактивной консоли powershell.exe (MTA) поднимает Start-ConfigDumpUi.Host.ps1
    в скрытом STA-процессе и сразу возвращает приглашение.
    Ярлык: scripts\Start-ConfigDumpUi.cmd — без чёрного окна на время загрузки WPF.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$exe = Join-Path -Path $PSHOME -ChildPath 'powershell.exe'
$hostScript = Join-Path -Path $PSScriptRoot -ChildPath 'Start-ConfigDumpUi.Boot.ps1'
if (-not (Test-Path -LiteralPath $hostScript -PathType Leaf)) {
    throw "Не найден $hostScript"
}
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $exe
$psi.Arguments = '-NoLogo -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $hostScript + '"'
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $true
$psi.WorkingDirectory = $PSScriptRoot
[void][System.Diagnostics.Process]::Start($psi)