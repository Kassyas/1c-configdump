# Лаунчер UI: тот же ProcessStartInfo, что Start-ConfigDumpUi.Host.
# Ловит -File, который в Windows PowerShell 5.1 не связывает -Switch:$false,
# а также кавычки, пробелы, $ и пустую строку в аргументах -Command.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$hostLib = Join-Path $repoRoot 'scripts\lib\powershell\ConfigDump.ProcessHost.ps1'
. $hostLib

function Get-LauncherHosts {
    $list = New-Object System.Collections.Generic.List[string]
    $winPs = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path -LiteralPath $winPs) {
        $list.Add($winPs)
    }
    $pwshCmd = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($pwshCmd -and -not $list.Contains($pwshCmd.Source)) {
        $list.Add($pwshCmd.Source)
    }
    if ($list.Count -eq 0) {
        throw 'Нужен powershell.exe 5.1 или pwsh'
    }
    return @($list.ToArray())
}

function New-LauncherProbe {
    param([string] $Directory)
    $path = Join-Path $Directory 'probe.ps1'
    $body = @'
param(
    [switch] $DepsGitFallback,
    [switch] $NoClear,
    [switch] $NoPullDeps,
    [switch] $NoStripFormCommands,
    [switch] $NoSyncManifest,
    [string] $Case,
    [string] $DestRoot,
    [string] $ExtensionRootName,
    [string] $Quoted,
    [string] $Dollar,
    [string] $EmptyOne,
    [int] $BatchSize,
    [string[]] $Tag,
    [string] $ResultPath
)
$fail = New-Object System.Collections.Generic.List[string]
$scriptBound = $PSBoundParameters
function Add-Fail([string] $Message) { $script:fail.Add($Message) | Out-Null }
function Test-Switch([string] $Name, [bool] $Expected) {
    if (-not $script:scriptBound.ContainsKey($Name)) {
        Add-Fail ("{0} not bound" -f $Name)
        return
    }
    $actual = [bool]$script:scriptBound[$Name]
    if ($actual -ne $Expected) {
        Add-Fail ("{0}={1}" -f $Name, $actual)
    }
}
Test-Switch 'DepsGitFallback' $false
Test-Switch 'NoClear' $false
Test-Switch 'NoPullDeps' $false
Test-Switch 'NoSyncManifest' $false
if ($Case -eq 'checked') {
    Test-Switch 'NoStripFormCommands' $true
}
else {
    Test-Switch 'NoStripFormCommands' $false
}
if ($DestRoot -ne 'F:\bin\My Ext') { Add-Fail ("dest=" + $DestRoot) }
if ($BatchSize -ne 40) { Add-Fail ("batch=" + $BatchSize) }
if (-not $PSBoundParameters.ContainsKey('EmptyOne')) { Add-Fail 'empty not bound' }
elseif ($EmptyOne.Length -ne 0) { Add-Fail ("emptyLen=" + $EmptyOne.Length) }
$tags = @($Tag)
if ($tags.Count -ne 2 -or $tags[0] -ne 'one two' -or $tags[1] -ne "o'brien") {
    Add-Fail ("tags=" + ($tags -join '|'))
}
$utf8 = New-Object System.Text.UTF8Encoding $false
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('ext=' + $ExtensionRootName)
$lines.Add('quoted=' + $Quoted)
$lines.Add('dollar=' + $Dollar)
if ($fail.Count -gt 0) {
    $lines.Add('FAIL')
    foreach ($item in $fail) { $lines.Add($item) }
    [System.IO.File]::WriteAllText($ResultPath, ($lines -join "`n"), $utf8)
    exit 1
}
$lines.Add('OK')
[System.IO.File]::WriteAllText($ResultPath, ($lines -join "`n"), $utf8)
exit 0
'@
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($path, $body, $utf8)
    return $path
}

function Invoke-LauncherProbe {
    param(
        [string] $PowerShellExe,
        [string] $ProbePath,
        [hashtable] $Bound,
        [string[]] $SwitchNames,
        [string[]] $AllowEmptyNames,
        [string] $ResultPath
    )
    if (Test-Path -LiteralPath $ResultPath) {
        Remove-Item -LiteralPath $ResultPath -Force
    }
    $argList = New-ConfigDumpPowerShellFileArgumentList `
        -ScriptPath $ProbePath `
        -BoundParameters $Bound `
        -SwitchNames $SwitchNames `
        -AllowEmptyNames $AllowEmptyNames
    if ($argList -contains '-File') {
        throw 'Argument list still uses -File'
    }
    $session = New-ConfigDumpRedirectedProcess `
        -FileName $PowerShellExe `
        -ArgumentList $argList `
        -WorkingDirectory (Split-Path -Parent $ProbePath)
    try {
        $null = $session.Process.WaitForExit(60000)
        $code = Get-ConfigDumpProcessExitCode -Process $session.Process -Session $session
        $stderr = ''
        if (Test-Path -LiteralPath $session.ErrFile) {
            $stderr = [System.IO.File]::ReadAllText($session.ErrFile)
        }
        $result = ''
        if (Test-Path -LiteralPath $ResultPath) {
            $result = [System.IO.File]::ReadAllText($ResultPath, (New-Object System.Text.UTF8Encoding $false))
        }
        return [pscustomobject]@{
            Code   = $code
            Stderr = $stderr
            Result = $result
            Args   = ($argList -join ' ')
        }
    }
    finally {
        Remove-Item -LiteralPath $session.OutFile, $session.ErrFile -Force -ErrorAction SilentlyContinue
    }
}

$extName = -join @(
    [char]0x0420, [char]0x0430, [char]0x0441, [char]0x0448, [char]0x0438,
    [char]0x0440, [char]0x0435, [char]0x043D, [char]0x0438, [char]0x0435,
    [char]0x041F, [char]0x043E, [char]0x0441, [char]0x043B,
    [char]0x041E, [char]0x0431
)
$quotedValue = 'say "hi" and ' + "o'brien"
$dollarValue = 'cost is $HOME and $false'

$root = Join-Path $env:TEMP ("configdump-launcher-" + [guid]::NewGuid().ToString('N'))
$probeDir = Join-Path (Join-Path $root 'dir with space') "o'brien"
New-Item -ItemType Directory -Path $probeDir -Force | Out-Null
$probe = New-LauncherProbe -Directory $probeDir
$switches = @('DepsGitFallback', 'NoClear', 'NoPullDeps', 'NoStripFormCommands', 'NoSyncManifest')

$failed = $false
try {
    foreach ($exe in @(Get-LauncherHosts)) {
        foreach ($caseName in @('unchecked', 'checked')) {
            $resultPath = Join-Path $root ($caseName + '.txt')
            $strip = $caseName -eq 'checked'
            $bound = @{
                DepsGitFallback      = $false
                NoClear              = $false
                NoPullDeps           = $false
                NoStripFormCommands  = $strip
                NoSyncManifest       = $false
                Case                 = $(if ($strip) { 'checked' } else { 'unchecked' })
                DestRoot             = 'F:\bin\My Ext'
                ExtensionRootName    = $extName
                Quoted               = $quotedValue
                Dollar               = $dollarValue
                EmptyOne             = ''
                BatchSize            = 40
                Tag                  = @('one two', "o'brien")
                ResultPath           = $resultPath
            }
            $run = Invoke-LauncherProbe `
                -PowerShellExe $exe `
                -ProbePath $probe `
                -Bound $bound `
                -SwitchNames $switches `
                -AllowEmptyNames @('EmptyOne') `
                -ResultPath $resultPath
            $hostName = Split-Path -Leaf $exe
            $caseFailed = $false
            if ($run.Code -ne 0 -or $run.Result -notmatch '(?m)^OK$') {
                Write-Output ("FAIL {0} {1} exit={2}" -f $hostName, $caseName, $run.Code)
                Write-Output $run.Result
                Write-Output $run.Stderr
                Write-Output $run.Args
                $caseFailed = $true
            }
            else {
                $extLine = ($run.Result -split "`n" | Where-Object { $_ -like 'ext=*' } | Select-Object -First 1)
                $quotedLine = ($run.Result -split "`n" | Where-Object { $_ -like 'quoted=*' } | Select-Object -First 1)
                $dollarLine = ($run.Result -split "`n" | Where-Object { $_ -like 'dollar=*' } | Select-Object -First 1)
                if ($extLine -ne ('ext=' + $extName)) {
                    Write-Output ("FAIL {0} {1} extension: {2}" -f $hostName, $caseName, $extLine)
                    $caseFailed = $true
                }
                if ($quotedLine -ne ('quoted=' + $quotedValue)) {
                    Write-Output ("FAIL {0} {1} quoted: {2}" -f $hostName, $caseName, $quotedLine)
                    $caseFailed = $true
                }
                if ($dollarLine -ne ('dollar=' + $dollarValue)) {
                    Write-Output ("FAIL {0} {1} dollar: {2}" -f $hostName, $caseName, $dollarLine)
                    $caseFailed = $true
                }
            }
            if ($caseFailed) { $failed = $true }
            else { Write-Output ("OK {0} {1}" -f $hostName, $caseName) }
        }
    }
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failed) {
    exit 1
}
function Test-QuotedProcessKeepsSpaces {
    $root = Join-Path $env:TEMP ("configdump quote {0}" -f ([Guid]::NewGuid().ToString('N').Substring(0, 8)))
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    try {
        $scriptPath = Join-Path $root 'echo args.py'
        $resultPath = Join-Path $root 'result.txt'
        $utf8 = New-Object System.Text.UTF8Encoding $false
        [System.IO.File]::WriteAllText($scriptPath, "import sys`nfrom pathlib import Path`nPath(sys.argv[2]).write_text(sys.argv[1], encoding='utf-8')`n", $utf8)
        $py = $null
        $candidate = Join-Path $env:LocalAppData 'Python\pythoncore-3.14-64\python.exe'
        if (Test-Path -LiteralPath $candidate) { $py = $candidate }
        if (-not $py) {
            foreach ($name in @('python', 'python3')) {
                $cmd = Get-Command $name -ErrorAction SilentlyContinue
                if (-not $cmd) { continue }
                if ($cmd.Source -like '*WindowsApps*') { continue }
                $py = $cmd.Source
                break
            }
        }
        if (-not $py) { throw 'python not found for space quoting test' }
        $payload = 'C:\Program Files\dump root'
        $proc = Start-ConfigDumpQuotedProcess -FilePath $py -ArgumentList @($scriptPath, $payload, $resultPath) -NoNewWindow
        if ($proc.ExitCode -ne 0) { throw "quoted process exit $($proc.ExitCode)" }
        $got = [System.IO.File]::ReadAllText($resultPath).Trim()
        if ($got -ne $payload) { throw "path with spaces was split: [$got]" }
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Test-QuotedProcessKeepsSpaces
Write-Output 'ci_launcher_args: PASS'
exit 0
