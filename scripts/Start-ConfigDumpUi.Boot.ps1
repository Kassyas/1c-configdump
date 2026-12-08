<#
.SYNOPSIS
    Быстрый вход UI: WPF-окно до разбора Host и каталога команд.

.DESCRIPTION
    Запускается из .cmd / Start-ConfigDumpUi.ps1. Показывает главное окно сразу
    после загрузки PresentationFramework, затем подключает Host.ps1 в том же scope.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName PresentationFramework
$script:WpfApp = New-Object System.Windows.Application
$global:ConfigDumpWpfApplicationCreated = $true
$script:WpfApp.ShutdownMode = [System.Windows.ShutdownMode]::OnMainWindowClose
$script:ScriptsRoot = (Resolve-Path -LiteralPath $PSScriptRoot).Path
$xamlPath = Join-Path -Path $script:ScriptsRoot -ChildPath 'lib\ui\MainWindow.xaml'
$script:Window = [System.Windows.Markup.XamlReader]::Parse([System.IO.File]::ReadAllText($xamlPath))
$script:WpfApp.MainWindow = $script:Window
$script:PollTimer = $null
$script:Window.ShowActivated = $true
$script:Window.Show()
try {
    $script:Window.Dispatcher.Invoke(
        [System.Action]{ },
        [System.Windows.Threading.DispatcherPriority]::Render
    )
}
catch { }
. (Join-Path -Path $script:ScriptsRoot -ChildPath 'Start-ConfigDumpUi.Host.ps1')
try {
    $script:WpfApp.Run() | Out-Null
}
finally {
    if ($script:PollTimer) { $script:PollTimer.Stop() }
    if (Get-Command -Name Stop-UiRun -ErrorAction SilentlyContinue) {
        Stop-UiRun
    }
}
