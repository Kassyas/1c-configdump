<#
.SYNOPSIS
    STA-процесс окна WPF Config Dump.

.DESCRIPTION
    Логика окна. Точка входа — Start-ConfigDumpUi.Boot.ps1 (окно до разбора этого файла).
    Прямой -File Host.ps1 по-прежнему поднимает окно сам.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:UiWindowPrecreated = ($null -ne $script:Window)
if (-not $script:UiWindowPrecreated) {
    Add-Type -AssemblyName PresentationFramework
    $script:WpfApp = New-Object System.Windows.Application
    $global:ConfigDumpWpfApplicationCreated = $true
    $script:WpfApp.ShutdownMode = [System.Windows.ShutdownMode]::OnMainWindowClose
}

if ([string]::IsNullOrWhiteSpace([string]$script:ScriptsRoot)) {
    $script:ScriptsRoot = (Resolve-Path -LiteralPath $PSScriptRoot).Path
}
$script:PowerShellLibRoot = Join-Path -Path $script:ScriptsRoot -ChildPath 'lib\powershell'
$script:ProcessHostLoaded = $false
$script:SettingsFieldsBuilt = $false
$script:UiLibsLoaded = $false

$script:Settings = $null
$script:ParamControls = @{}
$script:SettingControls = @{}
$script:SelectedCommand = $null
$script:RunSession = $null
if (-not $script:UiWindowPrecreated) {
    $script:PollTimer = $null
    $script:Window = $null
}
$script:WinFormsReady = $false

function Invoke-UiDispatcher {
    param(
        [Parameter(Mandatory = $true)]
        [scriptblock] $Action
    )
    if ($null -eq $script:Window) {
        & $Action
        return
    }
    $dispatcher = $script:Window.Dispatcher
    if ($dispatcher.CheckAccess()) {
        & $Action
    }
    else {
        $dispatcher.Invoke($Action)
    }
}

function Add-UiLogLine {
    param([string] $Text)
    if ($null -eq $script:Window) { return }
    $box = $script:Window.FindName('LogBox')
    $lineToAdd = [string]$Text
    Invoke-UiDispatcher -Action ({
        $box.AppendText($lineToAdd + [Environment]::NewLine)
        $box.CaretIndex = $box.Text.Length
        $box.ScrollToEnd()
    }.GetNewClosure())
}

function Set-UiStatus {
    param([string] $Text)
    if ($null -eq $script:Window) { return }
    $st = $script:Window.FindName('StatusText')
    $statusText = [string]$Text
    Invoke-UiDispatcher -Action ({ $st.Text = $statusText }.GetNewClosure())
}

function Get-UiErrorText {
    param($ErrorRecord)
    $parts = New-Object System.Collections.Generic.List[string]
    if ($ErrorRecord.Exception) {
        $null = $parts.Add([string]$ErrorRecord.Exception.Message)
    }
    if ($ErrorRecord.InvocationInfo -and $ErrorRecord.InvocationInfo.PositionMessage) {
        $null = $parts.Add([string]$ErrorRecord.InvocationInfo.PositionMessage)
    }
    if ($ErrorRecord.ScriptStackTrace) {
        $null = $parts.Add([string]$ErrorRecord.ScriptStackTrace)
    }
    return ($parts -join [Environment]::NewLine)
}

function Import-UiFileAtScriptScope {
    param([Parameter(Mandatory = $true)][string] $Path)
    $resolved = (Resolve-Path -LiteralPath $Path).Path
    $modName = 'ConfigDumpUi_' + [System.IO.Path]::GetFileNameWithoutExtension($resolved)
    if ($null -ne (Get-Module -Name $modName)) { return }
    $module = New-Module -Name $modName -ScriptBlock {
        param($FilePath)
        Set-StrictMode -Version Latest
        $ErrorActionPreference = 'Stop'
        . $FilePath
    } -ArgumentList $resolved
    $null = $module | Import-Module -DisableNameChecking -Global -WarningAction SilentlyContinue
}

function Import-UiLibsIfNeeded {
    if ($script:UiLibsLoaded) { return }
    # Defaults должен быть до Settings: Get-ConfigDumpDefaultSettings вызывает Get-ConfigDumpDefault*RootName.
    # Каждый файл — отдельный New-Module -Global; без Defaults команда не находится.
    Import-UiFileAtScriptScope -Path (Join-Path -Path $script:PowerShellLibRoot -ChildPath 'ConfigDump.Defaults.ps1')
    Import-UiFileAtScriptScope -Path (Join-Path -Path $script:PowerShellLibRoot -ChildPath 'ConfigDump.Settings.ps1')
    Import-UiFileAtScriptScope -Path (Join-Path -Path $script:PowerShellLibRoot -ChildPath 'ConfigDump.Commands.ps1')
    $script:Settings = Read-ConfigDumpSettings
    $script:UiLibsLoaded = $true
}

function Initialize-UiCommandList {
    $cmdList = $script:Window.FindName('CommandList')
    if ($null -eq $cmdList) { return }
    if ($cmdList.Items.Count -gt 0) { return }
    foreach ($c in @(Get-ConfigDumpCommandCatalog)) {
        $mark = if ($c.IsPrimary) { '★ ' } else { '    ' }
        $item = [pscustomobject]@{
            Display = ('{0}{1}' -f $mark, $c.Title)
            Command = $c
        }
        $null = $cmdList.Items.Add($item)
    }
}

function Import-UiProcessHostIfNeeded {
    if ($script:ProcessHostLoaded) { return }
    Import-UiFileAtScriptScope -Path (Join-Path -Path $script:PowerShellLibRoot -ChildPath 'ConfigDump.ProcessHost.ps1')
    $script:ProcessHostLoaded = $true
}

function Bring-ConfigDumpUiWindowToFront {
    param($Window)
    if ($null -eq $Window) { return }
    try {
        $Window.WindowState = [System.Windows.WindowState]::Normal
        [void]$Window.Activate()
        $Window.Topmost = $true
        $Window.Topmost = $false
        [void]$Window.Focus()
    }
    catch { }
}

function Initialize-UiWinForms {
    if ($script:WinFormsReady) { return }
    Add-Type -AssemblyName System.Windows.Forms
    try {
        [System.Windows.Forms.Application]::EnableVisualStyles()
    }
    catch { }
    $script:WinFormsReady = $true
}

function New-UiFieldBlock {
    param(
        $Definition,
        $InitialValue,
        [switch] $ReadOnly
    )
    $root = New-Object System.Windows.Controls.StackPanel
    $root.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10)

    $title = New-Object System.Windows.Controls.TextBlock
    $title.Text = [string]$Definition.Title
    $title.FontWeight = [System.Windows.FontWeights]::SemiBold
    $null = $root.Children.Add($title)

    $hint = New-Object System.Windows.Controls.TextBlock
    $hint.Text = [string]$Definition.Description
    $hint.TextWrapping = 'Wrap'
    $hint.Foreground = [System.Windows.Media.Brushes]::DimGray
    $hint.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
    $null = $root.Children.Add($hint)

    $control = $null
    switch ($Definition.Kind) {
        'switch' {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Content = $Definition.Name
            if ($InitialValue -eq $true) { $cb.IsChecked = $true } else { $cb.IsChecked = $false }
            $cb.IsEnabled = -not $ReadOnly
            $control = $cb
            $null = $root.Children.Add($cb)
        }
        'choice' {
            $combo = New-Object System.Windows.Controls.ComboBox
            foreach ($c in @($Definition.Choices)) {
                $null = $combo.Items.Add([string]$c)
            }
            $want = [string]$InitialValue
            $idx = -1
            for ($i = 0; $i -lt $combo.Items.Count; $i++) {
                if ([string]$combo.Items[$i] -eq $want) {
                    $idx = $i
                    break
                }
            }
            if ($idx -lt 0 -and $combo.Items.Count -gt 0) { $idx = 0 }
            $combo.IsEnabled = -not $ReadOnly
            $null = $root.Children.Add($combo)
            # SelectedItem до попадания в дерево даёт NRE; SelectedIndex — после Add.
            if ($idx -ge 0) {
                try { $combo.SelectedIndex = $idx } catch { }
            }
            $control = $combo
        }
        default {
            $row = New-Object System.Windows.Controls.DockPanel
            $tb = New-Object System.Windows.Controls.TextBox
            $tb.Text = if ($null -eq $InitialValue) { '' } else { [string]$InitialValue }
            $tb.IsReadOnly = [bool]$ReadOnly
            if ($Definition.Kind -eq 'pathFile' -or $Definition.Kind -eq 'pathDir') {
                $btn = New-Object System.Windows.Controls.Button
                $btn.Content = '...'
                $btn.Width = 32
                $btn.Margin = New-Object System.Windows.Thickness(6, 0, 0, 0)
                $btn.IsEnabled = -not $ReadOnly
                [System.Windows.Controls.DockPanel]::SetDock($btn, 'Right')
                $kind = [string]$Definition.Kind
                $btn.Tag = @{ Box = $tb; Kind = $kind }
                $btn.Add_Click({
                    param($sender, $e)
                    $tag = $sender.Tag
                    $box = $tag.Box
                    if ($tag.Kind -eq 'pathDir') {
                        Initialize-UiWinForms
                        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
                        if (-not [string]::IsNullOrWhiteSpace($box.Text) -and (Test-Path -LiteralPath $box.Text)) {
                            $dlg.SelectedPath = $box.Text
                        }
                        $result = $dlg.ShowDialog()
                        if ($result -eq [System.Windows.Forms.DialogResult]::OK) {
                            $box.Text = $dlg.SelectedPath
                        }
                    }
                    else {
                        $dlg = New-Object Microsoft.Win32.OpenFileDialog
                        $dlg.CheckFileExists = $false
                        if ($dlg.ShowDialog()) { $box.Text = $dlg.FileName }
                    }
                })
                $null = $row.Children.Add($btn)
            }
            $null = $row.Children.Add($tb)
            $control = $tb
            $null = $root.Children.Add($row)
        }
    }
    return [pscustomobject]@{ Panel = $root; Control = $control; Definition = $Definition }
}

function Get-UiControlValue {
    param($Block)
    $def = $Block.Definition
    $c = $Block.Control
    switch ($def.Kind) {
        'switch' { return [bool]$c.IsChecked }
        'choice' {
            if ($null -eq $c.SelectedItem) { return '' }
            return [string]$c.SelectedItem
        }
        'int' {
            $t = $c.Text.Trim()
            $n = 0
            if ([int]::TryParse($t, [ref]$n)) { return $n }
            return $t
        }
        default { return $c.Text }
    }
}

function Test-UiMapHasKey {
    param($Map, [string] $Key)
    if ($null -eq $Map) { return $false }
    if ($Map -is [System.Collections.IDictionary]) {
        return [bool]$Map.Contains($Key)
    }
    return $false
}

function Get-UiInitialForParam {
    param($Definition, $Command)
    if ($Command -and (Test-UiMapHasKey -Map $Command.Locked -Key $Definition.Name)) {
        return $Command.Locked[$Definition.Name]
    }
    $key = $Definition.SettingKey
    if (Test-UiMapHasKey -Map $script:Settings -Key $key) {
        return $script:Settings[$key]
    }
    return ''
}

function Show-UiCommandParameters {
    param($Command)
    Import-UiLibsIfNeeded
    $hostPanel = $script:Window.FindName('ParamHost')
    if ($null -eq $hostPanel) { return }
    $hostPanel.Children.Clear()
    $script:ParamControls = @{}
    if ($null -eq $Command) { return }
    Resolve-ConfigDumpCommandParameters -Command $Command
    foreach ($p in @($Command.Parameters)) {
        $locked = Test-UiMapHasKey -Map $Command.Locked -Key $p.Name
        $init = Get-UiInitialForParam -Definition $p -Command $Command
        $block = New-UiFieldBlock -Definition $p -InitialValue $init -ReadOnly:$locked
        $script:ParamControls[$p.Name] = $block
        $null = $hostPanel.Children.Add($block.Panel)
    }
}

function Show-UiSettingsFields {
    Import-UiLibsIfNeeded
    $hostPanel = $script:Window.FindName('SettingsHost')
    if ($null -eq $hostPanel) { return }
    $hostPanel.Children.Clear()
    $script:SettingControls = @{}
    foreach ($d in @(Get-ConfigDumpSettingDefinitions)) {
        $init = ''
        if (Test-UiMapHasKey -Map $script:Settings -Key $d.Name) {
            $init = $script:Settings[$d.Name]
        }
        $block = New-UiFieldBlock -Definition $d -InitialValue $init
        $script:SettingControls[$d.Name] = $block
        $null = $hostPanel.Children.Add($block.Panel)
    }
    $script:SettingsFieldsBuilt = $true
}

function Read-UiSettingsFromForm {
    $ht = [ordered]@{}
    $defaults = Get-ConfigDumpDefaultSettings
    foreach ($key in @($defaults.Keys)) {
        if ($script:SettingControls.ContainsKey($key)) {
            $ht[$key] = Get-UiControlValue -Block $script:SettingControls[$key]
        }
        else {
            $ht[$key] = $defaults[$key]
        }
    }
    return $ht
}

function Read-UiBoundParameters {
    param($Command)
    Resolve-ConfigDumpCommandParameters -Command $Command
    $bound = @{}
    foreach ($p in @($Command.Parameters)) {
        if (-not $script:ParamControls.ContainsKey($p.Name)) { continue }
        $val = Get-UiControlValue -Block $script:ParamControls[$p.Name]
        if ($p.Kind -eq 'switch') {
            $bound[$p.Name] = [bool]$val
            continue
        }
        if ($p.Name -eq 'Files') {
            $text = [string]$val
            if ([string]::IsNullOrWhiteSpace($text)) { continue }
            $bound['Files'] = @($text.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            continue
        }
        if ([string]::IsNullOrWhiteSpace([string]$val) -and -not $p.AllowEmpty) {
            continue
        }
        $bound[$p.Name] = $val
    }
    if ($Command.Locked) {
        foreach ($k in @($Command.Locked.Keys)) {
            $bound[$k] = $Command.Locked[$k]
        }
    }
    return $bound
}

function Stop-UiRun {
    if ($null -eq $script:RunSession) { return }
    try {
        if ($script:RunSession.Process -and -not $script:RunSession.Process.HasExited) {
            $script:RunSession.Process.Kill()
            Add-UiLogLine 'Процесс остановлен пользователем.'
        }
    }
    catch {
        Add-UiLogLine ("Не удалось остановить: {0}" -f $_.Exception.Message)
    }
}

function Complete-UiRunIfNeeded {
    try {
        if ($null -eq $script:RunSession) { return }
        $proc = $script:RunSession.Process
        if ($null -eq $proc) { return }
        Read-ConfigDumpRedirectedProcessOutput -Session $script:RunSession -OnOutputLine { param($line) Add-UiLogLine $line }
        $proc.Refresh()
        if (-not $proc.HasExited) { return }
        if ($script:PollTimer) { $script:PollTimer.Stop() }
        $code = Get-ConfigDumpProcessExitCode -Process $proc -Session $script:RunSession
        Read-ConfigDumpRedirectedProcessOutput -Session $script:RunSession -OnOutputLine { param($line) Add-UiLogLine $line }
        if ($null -eq $code) {
            $codeText = 'н/д'
        }
        else {
            $codeText = [string]$code
        }
        Add-UiLogLine ('Код выхода: ' + $codeText)
        Set-UiStatus ('Завершено, код ' + $codeText)
        $script:Window.FindName('BtnRun').IsEnabled = $true
        $script:Window.FindName('BtnStop').IsEnabled = $false
        $script:RunSession = $null
    }
    catch {
        Add-UiLogLine ("Ошибка опроса процесса: {0}" -f $_.Exception.Message)
    }
}

function Reset-UiRunButtons {
    try {
        if ($null -ne $script:Window) {
            $script:Window.FindName('BtnRun').IsEnabled = $true
            $script:Window.FindName('BtnStop').IsEnabled = $false
        }
    }
    catch { }
}

function Start-UiRun {
    try {
        Import-UiLibsIfNeeded
        Import-UiProcessHostIfNeeded
        if ($null -eq $script:SelectedCommand) { return }
        if ($script:RunSession) {
            [System.Windows.MessageBox]::Show('Дождитесь завершения текущей команды или нажмите «Остановить».') | Out-Null
            return
        }
        $cmd = $script:SelectedCommand
        $bound = Read-UiBoundParameters -Command $cmd
        $scriptPath = Join-Path -Path $script:ScriptsRoot -ChildPath $cmd.ScriptName
        if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
            [System.Windows.MessageBox]::Show("Не найден скрипт: $scriptPath") | Out-Null
            return
        }
        $allowEmptyNames = @(
            @($cmd.Parameters) |
                Where-Object { $_.AllowEmpty } |
                ForEach-Object { [string]$_.Name }
        )
        $argList = New-ConfigDumpPowerShellFileArgumentList `
            -ScriptPath $scriptPath `
            -BoundParameters $bound `
            -SwitchNames @($cmd.SwitchNames) `
            -AllowEmptyNames $allowEmptyNames
        $psExe = Join-Path -Path $PSHOME -ChildPath 'powershell.exe'
        Add-UiLogLine ('========== {0} ==========' -f $cmd.Title)
        Add-UiLogLine ('powershell.exe {0}' -f ($argList -join ' '))
        Set-UiStatus 'Выполняется…'
        $script:Window.FindName('BtnRun').IsEnabled = $false
        $script:Window.FindName('BtnStop').IsEnabled = $true
        $envMap = @{
            PYTHONUTF8            = '1'
            PYTHONIOENCODING      = 'utf-8'
            CONFIGDUMP_UI_CHILD   = ''
        }
        $script:RunSession = New-ConfigDumpRedirectedProcess -FileName $psExe -ArgumentList $argList -WorkingDirectory $script:ScriptsRoot -Environment $envMap
        if ($null -eq $script:PollTimer) {
            $script:PollTimer = New-Object System.Windows.Threading.DispatcherTimer
            $script:PollTimer.Interval = [TimeSpan]::FromMilliseconds(400)
            $script:PollTimer.Add_Tick({
                try { Complete-UiRunIfNeeded }
                catch { Add-UiLogLine ("Ошибка таймера: {0}" -f $_.Exception.Message) }
            })
        }
        $script:PollTimer.Start()
    }
    catch {
        Add-UiLogLine ("Не удалось запустить: {0}" -f $_.Exception.Message)
        Set-UiStatus 'Ошибка запуска'
        Reset-UiRunButtons
        [System.Windows.MessageBox]::Show(("Не удалось запустить команду:`n{0}" -f $_.Exception.Message)) | Out-Null
    }
}

function Save-UiCommandValuesToSettings {
    if ($null -eq $script:SelectedCommand) { return }
    foreach ($p in @($script:SelectedCommand.Parameters)) {
        if (-not $script:ParamControls.ContainsKey($p.Name)) { continue }
        if ($p.Kind -eq 'switch') { continue }
        $val = Get-UiControlValue -Block $script:ParamControls[$p.Name]
        $key = $p.SettingKey
        if ([string]::IsNullOrWhiteSpace($key)) { $key = $p.Name }
        $script:Settings[$key] = $val
    }
    Save-ConfigDumpSettings -Settings $script:Settings
    if ($script:SettingsFieldsBuilt) { Show-UiSettingsFields }
    Set-UiStatus 'Параметры команды записаны в настройки.'
}

if (-not $script:UiWindowPrecreated) {
    $xamlPath = Join-Path -Path $script:ScriptsRoot -ChildPath 'lib\ui\MainWindow.xaml'
    $script:Window = [System.Windows.Markup.XamlReader]::Parse([System.IO.File]::ReadAllText($xamlPath))
}
$script:UiBootstrapped = $false

$script:Window.FindName('CommandList').Add_SelectionChanged({
    try {
        $list = $script:Window.FindName('CommandList')
        if ($null -eq $list) { return }
        $sel = $list.SelectedItem
        if ($null -eq $sel) { return }
        $script:SelectedCommand = $sel.Command
        $titleBox = $script:Window.FindName('CommandTitle')
        $descBox = $script:Window.FindName('CommandDescription')
        if ($null -ne $titleBox) { $titleBox.Text = [string]$sel.Command.Title }
        if ($null -ne $descBox) { $descBox.Text = [string]$sel.Command.Description }
        Show-UiCommandParameters -Command $sel.Command
    }
    catch {
        [System.Windows.MessageBox]::Show(("Не удалось показать параметры команды:`n{0}" -f (Get-UiErrorText $_))) | Out-Null
    }
})

$script:Window.FindName('BtnRun').Add_Click({ Start-UiRun })
$script:Window.FindName('BtnStop').Add_Click({ Stop-UiRun })
$script:Window.FindName('BtnSaveParams').Add_Click({ Save-UiCommandValuesToSettings })
$script:Window.FindName('BtnSaveSettings').Add_Click({
    if (-not $script:SettingsFieldsBuilt) { Show-UiSettingsFields }
    $script:Settings = Read-UiSettingsFromForm
    Save-ConfigDumpSettings -Settings $script:Settings
    if ($script:SelectedCommand) { Show-UiCommandParameters -Command $script:SelectedCommand }
    Set-UiStatus 'Настройки сохранены.'
})
$script:Window.FindName('BtnResetSettings').Add_Click({
    Import-UiLibsIfNeeded
    $script:Settings = Get-ConfigDumpDefaultSettings
    Save-ConfigDumpSettings -Settings $script:Settings
    Show-UiSettingsFields
    if ($script:SelectedCommand) { Show-UiCommandParameters -Command $script:SelectedCommand }
    Set-UiStatus 'Настройки сброшены к умолчаниям скриптов.'
})
$script:Window.FindName('BtnCopyLog').Add_Click({
    [System.Windows.Clipboard]::SetText($script:Window.FindName('LogBox').Text)
})
$script:Window.FindName('BtnClearLog').Add_Click({
    $script:Window.FindName('LogBox').Clear()
})

$script:Window.FindName('MainTabs').Add_SelectionChanged({
    param($sender, $e)
    if ($null -eq $sender -or $null -eq $e) { return }
    if (-not [object]::ReferenceEquals($e.OriginalSource, $sender)) { return }
    if ($sender.SelectedIndex -eq 1 -and -not $script:SettingsFieldsBuilt) {
        Show-UiSettingsFields
    }
})

function Initialize-UiAfterFirstPaint {
    if ($script:UiBootstrapped) { return }
    $script:UiBootstrapped = $true
    try {
        Import-UiLibsIfNeeded
        Initialize-UiCommandList
        Set-UiStatus 'Готово'
        $null = $script:Window.Dispatcher.BeginInvoke(
            [System.Windows.Threading.DispatcherPriority]::Background,
            [System.Action]{
                $list = $script:Window.FindName('CommandList')
                if ($null -ne $list -and $list.Items.Count -gt 0 -and $list.SelectedIndex -lt 0) {
                    $list.SelectedIndex = 0
                }
            }
        )
    }
    catch {
        [System.Windows.MessageBox]::Show(("Не удалось заполнить список команд:`n{0}" -f (Get-UiErrorText $_))) | Out-Null
    }
}

$script:Window.ShowActivated = $true
$script:Window.Add_Loaded({
    Bring-ConfigDumpUiWindowToFront -Window $script:Window
})
if ($script:UiWindowPrecreated) {
    Initialize-UiAfterFirstPaint
    return
}
$script:Window.Add_ContentRendered({ Initialize-UiAfterFirstPaint })

try {
    $script:WpfApp.Run($script:Window) | Out-Null
}
finally {
    if ($script:PollTimer) { $script:PollTimer.Stop() }
    Stop-UiRun
}
