# Запуск внешних CLI с перенаправлением stdout/stderr в файлы (PS 5.1, без блокировок).

Set-StrictMode -Version Latest

if (-not ('ConfigDumpStreamPump' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Threading;
public static class ConfigDumpStreamPump {
    public static Thread Start(Stream source, string path) {
        Thread t = new Thread(delegate() {
            using (FileStream fs = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.Read)) {
                byte[] buf = new byte[4096];
                int n;
                while ((n = source.Read(buf, 0, buf.Length)) > 0) {
                    fs.Write(buf, 0, n);
                    fs.Flush();
                }
            }
        });
        t.IsBackground = true;
        t.Start();
        return t;
    }
}
'@
}

function ConvertTo-ConfigDumpPowerShellSingleQuoted {
    <#
    .SYNOPSIS
        Литерал PowerShell в одинарных кавычках. $ и пробелы не раскрываются.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string] $Text
    )
    return "'" + ($Text -replace "'", "''") + "'"
}

function New-ConfigDumpPowerShellFileArgumentList {
    <#
    .SYNOPSIS
        Аргументы powershell.exe для команды UI.

    .NOTES
        Не -File: в Windows PowerShell 5.1 аргументы -File — строки, и
        -Switch:$false не приводится к switch («Cannot convert value System.String»).
        -Command разбирает $false уже внутри дочернего процесса.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $ScriptPath,
        [Parameter(Mandatory = $true)]
        [hashtable] $BoundParameters,
        [string[]] $SwitchNames = @(),
        [string[]] $AllowEmptyNames = @()
    )
    $call = New-Object System.Collections.Generic.List[string]
    $null = $call.Add('&')
    $null = $call.Add((ConvertTo-ConfigDumpPowerShellSingleQuoted -Text $ScriptPath))

    $switchSet = @{}
    foreach ($n in $SwitchNames) { $switchSet[$n] = $true }
    $allowEmptySet = @{}
    foreach ($n in $AllowEmptyNames) { $allowEmptySet[$n] = $true }

    foreach ($key in ($BoundParameters.Keys | Sort-Object)) {
        $val = $BoundParameters[$key]
        if ($switchSet.ContainsKey($key)) {
            if ($val -eq $true) {
                $null = $call.Add("-$key")
            }
            elseif ($val -eq $false) {
                # Явный false с формы перекрывает true в user.settings.json.
                # Доллар без кавычек: -Command подставляет булево $false, а не строку.
                $null = $call.Add("-$key" + ':$false')
            }
            continue
        }
        if ($null -eq $val) { continue }
        if ($val -is [System.Array]) {
            $arr = @($val)
            if ($arr.Count -eq 0) { continue }
            # -Command в 5.1 не принимает повтор одного параметра: нужен -Tag 'a','b'.
            $literals = New-Object System.Collections.Generic.List[string]
            foreach ($item in $arr) {
                $t = [string]$item
                if ([string]::IsNullOrWhiteSpace($t)) { continue }
                $null = $literals.Add((ConvertTo-ConfigDumpPowerShellSingleQuoted -Text $t.Trim()))
            }
            if ($literals.Count -eq 0) { continue }
            $null = $call.Add("-$key")
            $null = $call.Add(($literals -join ','))
            continue
        }
        $text = [string]$val
        if ($text.Length -eq 0) {
            if (-not $allowEmptySet.ContainsKey($key)) { continue }
            $null = $call.Add("-$key")
            $null = $call.Add((ConvertTo-ConfigDumpPowerShellSingleQuoted -Text ''))
            continue
        }
        $null = $call.Add("-$key")
        $null = $call.Add((ConvertTo-ConfigDumpPowerShellSingleQuoted -Text $text))
    }

    $parts = New-Object System.Collections.Generic.List[string]
    $null = $parts.Add('-NoProfile')
    $null = $parts.Add('-ExecutionPolicy')
    $null = $parts.Add('Bypass')
    $null = $parts.Add('-Command')
    $null = $parts.Add(($call -join ' '))
    return @($parts.ToArray())
}

function ConvertTo-ConfigDumpProcessCommandLine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]] $ArgumentList
    )
    $quoted = New-Object System.Collections.Generic.List[string]
    foreach ($item in $ArgumentList) {
        $s = if ($null -eq $item) { '' } else { [string]$item }
        if ($s.Length -eq 0) {
            $null = $quoted.Add('""')
            continue
        }
        if ($s -match '[ \t"]') {
            $null = $quoted.Add(('"{0}"' -f ($s.Replace('"', '\"'))))
        }
        else {
            $null = $quoted.Add($s)
        }
    }
    return ($quoted -join ' ')
}

function Start-ConfigDumpQuotedProcess {
    <#
    .SYNOPSIS
        Запуск с командной строкой как есть. Start-Process -ArgumentList в PS 5.1
        повторно кавычит строку и режет пути по пробелу (код 2 у Python и конфигуратора).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $FilePath,
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]] $ArgumentList,
        [string] $RedirectStandardOutput = '',
        [string] $RedirectStandardError = '',
        [switch] $NoNewWindow
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = ConvertTo-ConfigDumpProcessCommandLine -ArgumentList $ArgumentList
    $psi.UseShellExecute = $false
    if ($NoNewWindow) {
        $psi.CreateNoWindow = $true
    }
    $redirectOut = -not [string]::IsNullOrWhiteSpace($RedirectStandardOutput)
    $redirectErr = -not [string]::IsNullOrWhiteSpace($RedirectStandardError)
    if ($redirectOut) { $psi.RedirectStandardOutput = $true }
    if ($redirectErr) { $psi.RedirectStandardError = $true }

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    if (-not $proc.Start()) {
        throw "Не удалось запустить процесс: $FilePath"
    }
    $outThread = $null
    $errThread = $null
    if ($redirectOut) {
        $outThread = [ConfigDumpStreamPump]::Start($proc.StandardOutput.BaseStream, $RedirectStandardOutput)
    }
    if ($redirectErr) {
        $errThread = [ConfigDumpStreamPump]::Start($proc.StandardError.BaseStream, $RedirectStandardError)
    }
    $proc.WaitForExit()
    if ($outThread) { [void]$outThread.Join(15000) }
    if ($errThread) { [void]$errThread.Join(15000) }
    $proc.Refresh()
    return $proc
}

function New-ConfigDumpRedirectedProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $FileName,
        # object[], а не string[]: PS 5.1 отвергает [string[]] с пустым элементом
        # («Cannot bind argument ... because it is an empty string») ещё до входа в функцию.
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]] $ArgumentList,
        [string] $WorkingDirectory = '',
        [hashtable] $Environment = @{}
    )
    $guid = [Guid]::NewGuid().ToString('N')
    $outFile = Join-Path -Path $env:TEMP -ChildPath ("configdump-ui-{0}-out.txt" -f $guid)
    $errFile = Join-Path -Path $env:TEMP -ChildPath ("configdump-ui-{0}-err.txt" -f $guid)
    New-Item -ItemType File -Path $outFile -Force | Out-Null
    New-Item -ItemType File -Path $errFile -Force | Out-Null

    $commandLine = ConvertTo-ConfigDumpProcessCommandLine -ArgumentList $ArgumentList
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FileName
    $psi.Arguments = $commandLine
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $psi.WorkingDirectory = $WorkingDirectory
    }
    foreach ($ek in @($Environment.Keys)) {
        $val = [string]$Environment[$ek]
        if ([string]::IsNullOrEmpty($val)) {
            if ($psi.EnvironmentVariables.ContainsKey($ek)) {
                $psi.EnvironmentVariables.Remove($ek)
            }
            continue
        }
        $psi.EnvironmentVariables[$ek] = $val
    }
    $psi.EnvironmentVariables['PYTHONUTF8'] = '1'
    $psi.EnvironmentVariables['PYTHONIOENCODING'] = 'utf-8'
    if ($psi.EnvironmentVariables.ContainsKey('CONFIGDUMP_UI_CHILD')) {
        $psi.EnvironmentVariables.Remove('CONFIGDUMP_UI_CHILD')
    }

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    if (-not $proc.Start()) {
        throw "Не удалось запустить процесс: $FileName"
    }
    $outThread = [ConfigDumpStreamPump]::Start($proc.StandardOutput.BaseStream, $outFile)
    $errThread = [ConfigDumpStreamPump]::Start($proc.StandardError.BaseStream, $errFile)

    return [pscustomobject]@{
        Process    = $proc
        OutFile    = $outFile
        ErrFile    = $errFile
        OutOffset  = 0
        ErrOffset  = 0
        OutThread  = $outThread
        ErrThread  = $errThread
    }
}

function Get-ConfigDumpProcessExitCode {
    <#
    .SYNOPSIS
        Код выхода после завершения. В PS 5.1 ExitCode пустой, пока не вызван WaitForExit.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [System.Diagnostics.Process] $Process,
        $Session
    )
    $Process.Refresh()
    if (-not $Process.HasExited) {
        return $null
    }
    # Без таймаута: дождаться закрытия redirected stdout/stderr, иначе ExitCode = $null.
    $Process.WaitForExit()
    $Process.Refresh()
    if ($PSBoundParameters.ContainsKey('Session') -and $null -ne $Session) {
        if ($Session.OutThread) { [void]$Session.OutThread.Join(15000) }
        if ($Session.ErrThread) { [void]$Session.ErrThread.Join(15000) }
    }
    try {
        return [int]$Process.ExitCode
    }
    catch {
        return $null
    }
}

function Read-ConfigDumpRedirectedProcessOutput {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $Session,
        [scriptblock] $OnOutputLine
    )
    foreach ($pair in @(
            @{ File = $Session.OutFile; Prop = 'OutOffset' }
            @{ File = $Session.ErrFile; Prop = 'ErrOffset' }
        )) {
        if (-not (Test-Path -LiteralPath $pair.File)) { continue }
        $fs = [System.IO.File]::Open($pair.File, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $null = $fs.Seek($Session.($pair.Prop), [System.IO.SeekOrigin]::Begin)
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true, 1024, $true)
            try {
                $chunk = $sr.ReadToEnd()
                $Session.($pair.Prop) = $fs.Position
            }
            finally {
                $sr.Dispose()
            }
        }
        finally {
            $fs.Dispose()
        }
        if ([string]::IsNullOrEmpty($chunk)) { continue }
        foreach ($line in ($chunk -split "`r?`n")) {
            if ($OnOutputLine) { & $OnOutputLine $line }
        }
    }
}
