# Общие имена корней выгрузки по умолчанию (PS + согласовано с configdump.layout).

function Get-ConfigDumpDefaultMainConfigRootName {
    [CmdletBinding()]
    param()
    return 'Конфигурация'
}

function Get-ConfigDumpDefaultExtensionRootName {
    [CmdletBinding()]
    param()
    return 'Расширение'
}

# Путь к пользовательским настройкам UI (scripts\lib\ui\user.settings.json) относительно этого файла.
function Get-ConfigDumpUserSettingsPathLocal {
    [CmdletBinding()]
    param()
    $dir = Join-Path -Path $PSScriptRoot -ChildPath '..\ui'
    return [System.IO.Path]::GetFullPath((Join-Path -Path $dir -ChildPath 'user.settings.json'))
}

# Читает user.settings.json как hashtable (пустой hashtable, если файла нет). Без зависимости от модуля.
function Read-ConfigDumpUserSettingsFile {
    [CmdletBinding()]
    param()
    $result = @{}
    $path = Get-ConfigDumpUserSettingsPathLocal
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return $result
    }
    try {
        $raw = [System.IO.File]::ReadAllText($path, [System.Text.UTF8Encoding]::new($false))
        $json = $raw | ConvertFrom-Json
    }
    catch {
        return $result
    }
    foreach ($p in $json.PSObject.Properties) {
        $result[$p.Name] = $p.Value
    }
    return $result
}

# Подмешивать user.settings.json только при прямом CLI/UI-запуске скрипта.
# Пропуск: CONFIGDUMP_NO_USER_SETTINGS=1 (Load/Sync) или вложенный вызов & script.ps1 из другого скрипта.
function Test-ConfigDumpShouldApplyUserSettings {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        $Invocation = $null
    )
    if (-not [string]::IsNullOrWhiteSpace([string]$env:CONFIGDUMP_NO_USER_SETTINGS)) {
        return $false
    }
    if ($null -eq $Invocation) {
        return $true
    }
    $self = $null
    if ($Invocation.MyCommand -and $Invocation.MyCommand.Path) {
        $self = [System.IO.Path]::GetFullPath([string]$Invocation.MyCommand.Path)
    }
    $caller = $null
    if (-not [string]::IsNullOrWhiteSpace([string]$Invocation.PSCommandPath)) {
        $caller = [System.IO.Path]::GetFullPath([string]$Invocation.PSCommandPath)
    }
    if ($self -and $caller -and ($self -ne $caller)) {
        return $false
    }
    return $true
}

# Корень пакета ConfigDump (каталог со scripts\) — якорь относительных путей из user.settings.json.
function Get-ConfigDumpPackageRoot {
    [CmdletBinding()]
    param()
    return [System.IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot -ChildPath '..\..\..'))
}

# Относительные пути из settings — от корня пакета; абсолютные — GetFullPath.
# Не использовать для явных CLI-аргументов (у них cwd).
function Resolve-ConfigDumpSettingsPathValue {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string] $PathValue
    )
    if ([string]::IsNullOrWhiteSpace($PathValue)) {
        return $PathValue
    }
    $trimmed = $PathValue.Trim()
    if ([System.IO.Path]::IsPathRooted($trimmed)) {
        return [System.IO.Path]::GetFullPath($trimmed)
    }
    $anchor = Get-ConfigDumpPackageRoot
    return [System.IO.Path]::GetFullPath((Join-Path -Path $anchor -ChildPath $trimmed))
}

# Версия формата XML-выгрузки (атрибут version у MetaDataObject). По умолчанию — верх supportedRange профиля.
function Get-ConfigDumpDefaultDumpFormatVersion {
    [CmdletBinding()]
    param()
    $range = Get-ConfigDumpSupportedDumpFormatVersionRange
    return [string]$range.Max
}

# Нижняя поддерживаемая платформа toolkit (минор релиза 8.3.N) — из platformMinorByFormat для min профиля.
# Документация: README.md «Платформа 1С и версия формата выгрузки».
function Get-ConfigDumpMinimumSupportedPlatformMinor {
    [CmdletBinding()]
    param()
    $range = Get-ConfigDumpSupportedDumpFormatVersionRange
    $map = Get-ConfigDumpPlatformMinorByFormatMap
    $minFmt = [string]$range.Min
    if (-not $map.ContainsKey($minFmt)) {
        throw "platformMinorByFormat has no entry for supported minimum $minFmt"
    }
    return [int]$map[$minFmt]
}

function Get-ConfigDumpMinimumSupportedDumpFormatVersion {
    [CmdletBinding()]
    param()
    return (Get-ConfigDumpFormatVersionForPlatformRelease -PlatformMinor (Get-ConfigDumpMinimumSupportedPlatformMinor))
}

# Соответствие платформы 8.3.N → версия формата выгрузки (ИТС / замеры).
# 2.13+ берётся из platformMinorByFormat профиля. Ниже 2.13 профиля нет — карта остаётся здесь.
function Get-ConfigDumpFormatVersionForPlatformRelease {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [int] $PlatformMinor
    )
    $byMinor = @{}
    $profileMap = Get-ConfigDumpPlatformMinorByFormatMap
    foreach ($fmt in @($profileMap.Keys)) {
        $byMinor[[int]$profileMap[$fmt]] = [string]$fmt
    }
    if ($byMinor.ContainsKey($PlatformMinor)) {
        return [string]$byMinor[$PlatformMinor]
    }
    $belowProfile = @{
        10 = '2.4'; 11 = '2.5'; 12 = '2.6'; 13 = '2.7'; 14 = '2.8'; 15 = '2.9'
        16 = '2.9.1'; 17 = '2.10'; 18 = '2.11'; 19 = '2.12'
    }
    if ($belowProfile.ContainsKey($PlatformMinor)) {
        return [string]$belowProfile[$PlatformMinor]
    }
    if ($PlatformMinor -ge 28) {
        return '2.21'
    }
    return (Get-ConfigDumpDefaultDumpFormatVersion)
}

# Из пути к 1cv8.exe (каталог релиза платформы в пути) — версия формата выгрузки.
function Resolve-ConfigDumpFormatVersionFrom1CPath {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string] $PathTo1C
    )
    if ([string]::IsNullOrWhiteSpace($PathTo1C)) {
        return ''
    }
    if ($PathTo1C -match '(?i)[/\\]8\.5(?:\.|/|\\)') {
        return '2.21'
    }
    if ($PathTo1C -match '(?i)[/\\]8\.3\.(\d+)(?:\.\d+)?[/\\]') {
        return (Get-ConfigDumpFormatVersionForPlatformRelease -PlatformMinor ([int]$Matches[1]))
    }
    return ''
}

# Достаёт version= корня выгрузки из фрагмента XML (не <?xml version="1.0"?>).
function Get-ConfigDumpFormatVersionFromXmlHead {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string] $XmlHead
    )
    if ([string]::IsNullOrWhiteSpace($XmlHead)) {
        return ''
    }
    if ($XmlHead -match '<MetaDataObject\b[^>]*\bversion="([0-9]+(?:\.[0-9]+){1,2})"') {
        return $Matches[1]
    }
    if ($XmlHead -match '<ConfigDumpInfo\b[^>]*\bversion="([0-9]+(?:\.[0-9]+){1,2})"') {
        return $Matches[1]
    }
    if ($XmlHead -match '<PredefinedData\b[^>]*\bversion="([0-9]+(?:\.[0-9]+){1,2})"') {
        return $Matches[1]
    }
    # Любой version= кроме декларации XML.
    foreach ($m in [regex]::Matches($XmlHead, '(?<!<\?xml )version="([0-9]+(?:\.[0-9]+){1,2})"')) {
        $v = $m.Groups[1].Value
        if ($v -ne '1.0') {
            return $v
        }
    }
    return ''
}

# Запасной вариант без PathTo1C: наиболее частый MetaDataObject/@version в XML выгрузки.
# Предпочтительнее Resolve-ConfigDumpFormatVersionFrom1CPath (формат задаёт релиз платформы).
function Find-ConfigDumpFormatVersionInDumpRoot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $DumpRootFull,
        [int] $MaxFiles = 40
    )
    if (-not (Test-Path -LiteralPath $DumpRootFull -PathType Container)) {
        return ''
    }
    $counts = @{}
    $n = 0
    foreach ($f in [System.IO.Directory]::EnumerateFiles($DumpRootFull, '*.xml', [System.IO.SearchOption]::AllDirectories)) {
        if ($n -ge $MaxFiles) { break }
        $n++
        try {
            $head = ''
            $fs = [System.IO.File]::Open($f, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                $buf = New-Object byte[] 4096
                $read = $fs.Read($buf, 0, $buf.Length)
                $head = [System.Text.Encoding]::UTF8.GetString($buf, 0, $read)
            }
            finally { $fs.Dispose() }
        }
        catch { continue }
        $v = Get-ConfigDumpFormatVersionFromXmlHead -XmlHead $head
        if ([string]::IsNullOrWhiteSpace($v)) { continue }
        if (-not $counts.ContainsKey($v)) { $counts[$v] = 0 }
        $counts[$v] = [int]$counts[$v] + 1
    }
    if ($counts.Count -eq 0) { return '' }
    return [string](@($counts.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key)
}

# Сравнение версий формата («2.9.1», «2.20»).
function Test-ConfigDumpFormatVersionAtLeast {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $Current,
        [Parameter(Mandatory = $true)][string] $Minimum
    )
    $parse = {
        param([string]$s)
        $parts = @($s.Split('.') | ForEach-Object { [int]$_ })
        while ($parts.Count -lt 3) { $parts += 0 }
        return ,$parts
    }
    $a = & $parse $Current
    $b = & $parse $Minimum
    for ($i = 0; $i -lt 3; $i++) {
        if ($a[$i] -gt $b[$i]) { return $true }
        if ($a[$i] -lt $b[$i]) { return $false }
    }
    return $true
}

# CompatibilityMode / ConfigurationExtensionCompatibilityMode из минора платформы 8.3.N.
function Get-ConfigDumpCompatibilityModeForPlatformRelease {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [int] $PlatformMinor
    )
    return ("Version8_3_{0}" -f $PlatformMinor)
}

function Resolve-ConfigDumpCompatibilityModeFrom1CPath {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string] $PathTo1C
    )
    if ([string]::IsNullOrWhiteSpace($PathTo1C)) {
        return ''
    }
    if ($PathTo1C -match '(?i)[/\\]8\.5\.(\d+)(?:\.\d+)?[/\\]') {
        return ("Version8_5_{0}" -f [int]$Matches[1])
    }
    if ($PathTo1C -match '(?i)[/\\]8\.5(?:[/\\]|$)') {
        return 'Version8_5_1'
    }
    if ($PathTo1C -match '(?i)[/\\]8\.3\.(\d+)(?:\.\d+)?[/\\]') {
        return (Get-ConfigDumpCompatibilityModeForPlatformRelease -PlatformMinor ([int]$Matches[1]))
    }
    return ''
}

# Обратная карта формат → CompatibilityMode (для генерируемого Configuration.xml).
function Get-ConfigDumpCompatibilityModeForFormatVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $DumpFormatVersion
    )
    $fmt = $DumpFormatVersion.Trim()
    $map = Get-ConfigDumpPlatformMinorByFormatMap
    if ($map.ContainsKey($fmt)) {
        return (Get-ConfigDumpCompatibilityModeForPlatformRelease -PlatformMinor ([int]$map[$fmt]))
    }
    # Выше реестра профиля (8.5 / формат 2.21+), если карта эту версию не задаёт.
    if ($fmt -eq '2.21' -or (Test-ConfigDumpFormatVersionAtLeast -Current $fmt -Minimum '2.21')) {
        return 'Version8_5_1'
    }
    $belowProfile = @{
        '2.4' = 10; '2.5' = 11; '2.6' = 12; '2.7' = 13; '2.8' = 14; '2.9' = 15
        '2.9.1' = 16; '2.10' = 17; '2.11' = 18; '2.12' = 19
    }
    if ($belowProfile.ContainsKey($fmt)) {
        return (Get-ConfigDumpCompatibilityModeForPlatformRelease -PlatformMinor ([int]$belowProfile[$fmt]))
    }
    $maxFmt = [string](Get-ConfigDumpSupportedDumpFormatVersionRange).Max
    if (-not $map.ContainsKey($maxFmt)) {
        throw "platformMinorByFormat has no entry for supported maximum $maxFmt"
    }
    return (Get-ConfigDumpCompatibilityModeForPlatformRelease -PlatformMinor ([int]$map[$maxFmt]))
}

# Алиас python.exe из Microsoft Store пишет «Python was not found» и в Windows PowerShell 5.1
# с $ErrorActionPreference Stop роняет каскад заглушек исключением ScriptHalted.
function Resolve-ConfigDumpPythonExe {
    [CmdletBinding()]
    param(
        [string] $Preferred = ''
    )
    $candidates = New-Object System.Collections.Generic.List[string]
    $push = {
        param([string] $Value)
        if (-not [string]::IsNullOrWhiteSpace($Value)) {
            $candidates.Add($Value.Trim())
        }
    }
    & $push $Preferred
    foreach ($name in @($Preferred, 'python', 'python3')) {
        if ([string]::IsNullOrWhiteSpace($name)) { continue }
        if ($name -match '[\\/]' -or $name -match '(?i)\.exe$') { continue }
        foreach ($cmd in @(Get-Command -Name $name -All -ErrorAction SilentlyContinue)) {
            if ($cmd.CommandType -eq 'Application' -and -not [string]::IsNullOrWhiteSpace($cmd.Source)) {
                & $push $cmd.Source
            }
        }
    }
    $pyLauncher = Get-Command -Name 'py' -ErrorAction SilentlyContinue
    if ($pyLauncher -and $pyLauncher.Source -notmatch '(?i)WindowsApps') {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $exeLine = & $pyLauncher.Source -3 -c "import sys; print(sys.executable)" 2>$null
            if ($LASTEXITCODE -eq 0 -and $exeLine) {
                $last = @($exeLine) | Select-Object -Last 1
                & $push ([string]$last)
            }
        }
        catch { }
        finally {
            $ErrorActionPreference = $prevEap
        }
    }
    foreach ($wellKnown in @(
            (Join-Path $env:LOCALAPPDATA 'Python\pythoncore-3.14-64\python.exe'),
            (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python313\python.exe'),
            (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe'),
            (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python311\python.exe')
        )) {
        & $push $wellKnown
    }

    $seen = @{}
    foreach ($cand in $candidates) {
        $key = $cand.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        if ($cand -match '(?i)WindowsApps') { continue }
        if (-not (Test-Path -LiteralPath $cand -PathType Leaf)) { continue }
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $ok = $false
        try {
            $null = & $cand --version 2>&1
            $ok = ($LASTEXITCODE -eq 0)
        }
        catch {
            $ok = $false
        }
        finally {
            $ErrorActionPreference = $prevEap
        }
        if ($ok) {
            return (Resolve-Path -LiteralPath $cand).Path
        }
    }
    throw "Не найден рабочий интерпретатор Python (алиас WindowsApps пропущен). Укажите -PythonPath полным путём к python.exe."
}

# Профили формата 2.13–2.20 (свойства, mobile, Convert/Repair).
. (Join-Path -Path $PSScriptRoot -ChildPath 'ConfigDump.FormatProfile.ps1')
