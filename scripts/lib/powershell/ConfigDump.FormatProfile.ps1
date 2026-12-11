# Профили формата XML-выгрузки 2.13–2.20 (+ strip свойств 2.21 при понижении).
# Источник истины: scripts/lib/format-profile.json (extract из testdata/golden + allowlist).
# Подключается из ConfigDump.Defaults.ps1.

function Get-ConfigDumpFormatProfileDataPath {
    [CmdletBinding()]
    param()
    return (Join-Path -Path $PSScriptRoot -ChildPath '..\format-profile.json')
}

function Get-ConfigDumpFormatProfileData {
    [CmdletBinding()]
    param()
    if (Get-Variable -Name ConfigDumpFormatProfileData -Scope Script -ErrorAction SilentlyContinue) {
        if ($null -ne $script:ConfigDumpFormatProfileData) {
            return $script:ConfigDumpFormatProfileData
        }
    }
    $path = Get-ConfigDumpFormatProfileDataPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "format-profile.json not found: $path (run scripts/tools/extract-format-profile.py)"
    }
    $raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8
    $script:ConfigDumpFormatProfileData = $raw | ConvertFrom-Json
    return $script:ConfigDumpFormatProfileData
}

function Get-ConfigDumpSupportedDumpFormatVersionRange {
    [CmdletBinding()]
    param()
    $data = Get-ConfigDumpFormatProfileData
    return @{
        Min = [string]$data.supportedRange.min
        Max = [string]$data.supportedRange.max
    }
}

function Test-ConfigDumpFormatVersionSupported {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion
    )
    $range = Get-ConfigDumpSupportedDumpFormatVersionRange
    return (
        (Test-ConfigDumpFormatVersionAtLeast -Current $DumpFormatVersion -Minimum $range.Min) -and
        (Test-ConfigDumpFormatVersionAtLeast -Current $range.Max -Minimum $DumpFormatVersion)
    )
}

function Get-ConfigDumpFormatPropertyMinVersionMap {
    [CmdletBinding()]
    param()
    $data = Get-ConfigDumpFormatProfileData
    $map = [ordered]@{}
    foreach ($p in $data.propertyMinVersion.PSObject.Properties) {
        $map[$p.Name] = [string]$p.Value
    }
    return $map
}

function Get-ConfigDumpFormatMobileFunctionalityMinVersionMap {
    [CmdletBinding()]
    param()
    $data = Get-ConfigDumpFormatProfileData
    $map = [ordered]@{}
    foreach ($p in $data.mobileFunctionalityMinVersion.PSObject.Properties) {
        $map[$p.Name] = [string]$p.Value
    }
    return $map
}

function Get-ConfigDumpFormatMobileFunctionalitiesForVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion
    )
    $data = Get-ConfigDumpFormatProfileData
    $list = New-Object 'System.Collections.Generic.List[string]'
    foreach ($n in @($data.mobileBaseList)) {
        $list.Add([string]$n) | Out-Null
    }
    $map = Get-ConfigDumpFormatMobileFunctionalityMinVersionMap
    foreach ($name in $map.Keys) {
        if (Test-ConfigDumpFormatAllowsMobileFunctionality -DumpFormatVersion $DumpFormatVersion -FunctionalityName $name) {
            $list.Add($name) | Out-Null
        }
    }
    return ,$list.ToArray()
}

function Get-ConfigDumpFormatUsedMobileApplicationFunctionalitiesXml {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion
    )
    $data = Get-ConfigDumpFormatProfileData
    $useTrue = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($n in @($data.mobileUseTrue)) {
        [void]$useTrue.Add([string]$n)
    }
    $names = Get-ConfigDumpFormatMobileFunctionalitiesForVersion -DumpFormatVersion $DumpFormatVersion
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("`t`t`t<UsedMobileApplicationFunctionalities>")
    foreach ($name in $names) {
        $use = if ($useTrue.Contains($name)) { 'true' } else { 'false' }
        [void]$sb.AppendLine("`t`t`t`t<app:functionality>")
        [void]$sb.AppendLine("`t`t`t`t`t<app:functionality>$name</app:functionality>")
        [void]$sb.AppendLine("`t`t`t`t`t<app:use>$use</app:use>")
        [void]$sb.AppendLine("`t`t`t`t</app:functionality>")
    }
    [void]$sb.Append("`t`t`t</UsedMobileApplicationFunctionalities>")
    return $sb.ToString()
}

function Test-ConfigDumpFormatAllowsProperty {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion,
        [Parameter(Mandatory = $true)][string] $PropertyName
    )
    $map = Get-ConfigDumpFormatPropertyMinVersionMap
    if (-not $map.Contains($PropertyName)) {
        return $true
    }
    return (Test-ConfigDumpFormatVersionAtLeast -Current $DumpFormatVersion -Minimum ([string]$map[$PropertyName]))
}

function Test-ConfigDumpFormatAllowsMobileFunctionality {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion,
        [Parameter(Mandatory = $true)][string] $FunctionalityName
    )
    $map = Get-ConfigDumpFormatMobileFunctionalityMinVersionMap
    if (-not $map.Contains($FunctionalityName)) {
        return $true
    }
    return (Test-ConfigDumpFormatVersionAtLeast -Current $DumpFormatVersion -Minimum ([string]$map[$FunctionalityName]))
}

function Get-ConfigDumpFormatProfileDefaults {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion
    )
    $fmt = $DumpFormatVersion.Trim()
    $data = Get-ConfigDumpFormatProfileData
    $compat = Get-ConfigDumpCompatibilityModeForFormatVersion -DumpFormatVersion $fmt

    $interfaceCompat = 'Taxi'
    $modality = 'DontUse'
    $syncCall = 'DontUse'
    $dbTables = 'DontUse'
    $extCompat = $compat
    $defaultsNode = $null
    if ($data.defaultsByFormat -and $data.defaultsByFormat.PSObject.Properties.Name -contains $fmt) {
        $defaultsNode = $data.defaultsByFormat.$fmt
    }
    if ($defaultsNode) {
        # StrictMode: отсутствующее поле JSON (например DatabaseTablespacesUseMode до 2.16) нельзя читать точечно.
        $readDefault = {
            param($Name)
            $prop = $defaultsNode.PSObject.Properties[$Name]
            if ($null -eq $prop -or [string]::IsNullOrWhiteSpace([string]$prop.Value)) { return $null }
            return [string]$prop.Value
        }
        $v = & $readDefault 'InterfaceCompatibilityMode'
        if ($v) { $interfaceCompat = $v }
        $v = & $readDefault 'ModalityUseMode'
        if ($v) { $modality = $v }
        $v = & $readDefault 'SynchronousPlatformExtensionAndAddInCallUseMode'
        if ($v) { $syncCall = $v }
        $v = & $readDefault 'DatabaseTablespacesUseMode'
        if ($v) { $dbTables = $v }
        $v = & $readDefault 'CompatibilityMode'
        if ($v) { $compat = $v }
        $v = & $readDefault 'ConfigurationExtensionCompatibilityMode'
        if ($v) { $extCompat = $v }
    }

    return [pscustomobject]@{
        DumpFormatVersion                               = $fmt
        CompatibilityMode                               = $compat
        ConfigurationExtensionCompatibilityMode         = $extCompat
        InterfaceCompatibilityMode                      = $interfaceCompat
        ModalityUseMode                                 = $modality
        SynchronousPlatformExtensionAndAddInCallUseMode = $syncCall
        DatabaseTablespacesUseMode                      = $dbTables
        IncludeDefaultReportAppearanceTemplate          = (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $fmt -PropertyName 'DefaultReportAppearanceTemplate')
        IncludeDatabaseTablespacesUseMode               = (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $fmt -PropertyName 'DatabaseTablespacesUseMode')
        IncludeAllowedIncomingShareRequestTypes         = (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $fmt -PropertyName 'AllowedIncomingShareRequestTypes')
        IncludeTypeReductionMode                        = (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $fmt -PropertyName 'TypeReductionMode')
        IncludeLineNumberLength                         = (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $fmt -PropertyName 'LineNumberLength')
        IncludeUseOneCommand                            = (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $fmt -PropertyName 'UseOneCommand')
    }
}

function Remove-ConfigDumpXmlElementsByLocalName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $XmlText,
        [Parameter(Mandatory = $true)][string] $LocalName
    )
    $escaped = [regex]::Escape($LocalName)
    return [regex]::Replace(
        $XmlText,
        "(?s)\r?\n?[ \t]*<(?:[A-Za-z0-9_]+:)?$escaped(?:\s[^>]*)?(?:/>|>.*?</(?:[A-Za-z0-9_]+:)?$escaped>)",
        ''
    )
}

function Remove-ConfigDumpMobileFunctionalityBlock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $XmlText,
        [Parameter(Mandatory = $true)][string] $FunctionalityName
    )
    $escaped = [regex]::Escape($FunctionalityName)
    return [regex]::Replace(
        $XmlText,
        "(?s)\r?\n?[ \t]*<(?:[A-Za-z0-9_]+:)?functionality>\s*<(?:[A-Za-z0-9_]+:)?functionality>\s*$escaped\s*</(?:[A-Za-z0-9_]+:)?functionality>\s*<(?:[A-Za-z0-9_]+:)?use>[^<]*</(?:[A-Za-z0-9_]+:)?use>\s*</(?:[A-Za-z0-9_]+:)?functionality>",
        ''
    )
}

function Get-ConfigDumpCompatibilityModeRank {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string] $Mode
    )
    if ([string]::IsNullOrWhiteSpace($Mode)) { return -1 }
    if ($Mode -match '(?i)^Version8_5_(\d+)$') { return 500 + [int]$Matches[1] }
    if ($Mode -match '(?i)^Version8_3_(\d+)$') { return [int]$Matches[1] }
    return -1
}

function Update-ConfigDumpCompatibilityModeElementIfNewer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $XmlText,
        [Parameter(Mandatory = $true)][string] $ElementLocalName,
        [Parameter(Mandatory = $true)][string] $TargetMode
    )
    $escaped = [regex]::Escape($ElementLocalName)
    $targetRank = Get-ConfigDumpCompatibilityModeRank -Mode $TargetMode
    return [regex]::Replace(
        $XmlText,
        "(?s)(<$escaped>)([^<]*)(</$escaped>)",
        {
            param($m)
            $cur = $m.Groups[2].Value.Trim()
            $curRank = Get-ConfigDumpCompatibilityModeRank -Mode $cur
            if ($curRank -gt $targetRank -and $targetRank -ge 0) {
                return ($m.Groups[1].Value + $TargetMode + $m.Groups[3].Value)
            }
            return $m.Value
        }
    )
}

function Write-ConfigDumpFormatRepairWarning {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string] $Message)
    # Тот же канал, что Write-LogWarning в Load: консоль и, если сессия уже открыта, журнал.
    # Вложенная функция Load из модуля не видна, поэтому журнал пишется напрямую.
    Write-Warning $Message
    $logVar = Get-Variable -Name SessionLogFile -Scope Script -ErrorAction SilentlyContinue
    if ($null -eq $logVar -or [string]::IsNullOrWhiteSpace([string]$logVar.Value)) { return }
    $encVar = Get-Variable -Name SessionLogUtf8Bom -Scope Script -ErrorAction SilentlyContinue
    $enc = if ($null -ne $encVar -and $null -ne $encVar.Value) { $encVar.Value } else { New-Object System.Text.UTF8Encoding $true }
    try {
        $line = ('{0:yyyy-MM-dd HH:mm:ss} WARNING: {1}' -f (Get-Date), $Message)
        [System.IO.File]::AppendAllText([string]$logVar.Value, $line + [Environment]::NewLine, $enc)
    }
    catch { }
}

function Test-ConfigDumpFormatVersionToken {
    param([AllowEmptyString()][string] $Value)
    if ([string]::IsNullOrEmpty($Value)) { return $false }
    $parts = $Value.Split('.')
    if ($parts.Length -lt 2 -or $parts.Length -gt 3) { return $false }
    foreach ($p in $parts) {
        if ($p.Length -eq 0) { return $false }
        foreach ($ch in $p.ToCharArray()) {
            $code = [int]$ch
            if ($code -lt 48 -or $code -gt 57) { return $false }
        }
    }
    return $true
}

# Штамп формата уже целевой: есть version= кроме <?xml version="…">, и каждый такой токен равен цели.
function Test-ConfigDumpXmlFormatStampsAlreadyTarget {
    param(
        [AllowEmptyString()][string] $XmlText,
        [Parameter(Mandatory = $true)][string] $TargetVersion
    )
    $needle = 'version="'
    $decl = '<?xml '
    $idx = 0
    $found = $false
    $cmp = [System.StringComparison]::Ordinal
    while (($i = $XmlText.IndexOf($needle, $idx, $cmp)) -ge 0) {
        $isDecl = $false
        if ($i -ge $decl.Length -and $XmlText.Substring($i - $decl.Length, $decl.Length) -eq $decl) {
            $isDecl = $true
        }
        $start = $i + $needle.Length
        $end = $XmlText.IndexOf('"', $start, $cmp)
        if ($end -lt 0) { return $false }
        $val = $XmlText.Substring($start, $end - $start)
        $idx = $end + 1
        if ($isDecl) { continue }
        if (-not (Test-ConfigDumpFormatVersionToken -Value $val)) { continue }
        if ($val -ne $TargetVersion) { return $false }
        $found = $true
    }
    return $found
}

function Test-ConfigDumpXmlCompatModeNeedsLowering {
    param(
        [AllowEmptyString()][string] $XmlText,
        [Parameter(Mandatory = $true)][regex] $Regex,
        [Parameter(Mandatory = $true)][int] $TargetRank
    )
    if ($TargetRank -lt 0) { return $false }
    foreach ($m in $Regex.Matches($XmlText)) {
        $curRank = Get-ConfigDumpCompatibilityModeRank -Mode ($m.Groups[2].Value.Trim())
        if ($curRank -gt $TargetRank) { return $true }
    }
    return $false
}

function Test-ConfigDumpXmlAlreadyAtFormatPlan {
    param(
        [AllowEmptyString()][string] $XmlText,
        [Parameter(Mandatory = $true)] $Plan
    )
    if (-not (Test-ConfigDumpXmlFormatStampsAlreadyTarget -XmlText $XmlText -TargetVersion $Plan.DumpFormatVersion)) {
        return $false
    }
    $cmp = [System.StringComparison]::Ordinal
    foreach ($name in $Plan.StripNames) {
        if ($XmlText.IndexOf([string]$name, 0, $cmp) -ge 0) { return $false }
    }
    if ($XmlText.IndexOf('<ConfigurationExtensionCompatibilityMode>', 0, $cmp) -ge 0) {
        if (Test-ConfigDumpXmlCompatModeNeedsLowering -XmlText $XmlText -Regex $Plan.ExtensionCompatRegex -TargetRank $Plan.ExtensionCompatibilityModeRank) {
            return $false
        }
    }
    if ($XmlText.IndexOf('<CompatibilityMode>', 0, $cmp) -ge 0) {
        if (Test-ConfigDumpXmlCompatModeNeedsLowering -XmlText $XmlText -Regex $Plan.CompatRegex -TargetRank $Plan.CompatibilityModeRank) {
            return $false
        }
    }
    return $true
}

function Invoke-ConfigDumpCompatibilityModeReplace {
    param(
        [AllowEmptyString()][string] $XmlText,
        [Parameter(Mandatory = $true)][string] $ElementNeedle,
        [Parameter(Mandatory = $true)][regex] $Regex,
        [Parameter(Mandatory = $true)][string] $TargetMode,
        [Parameter(Mandatory = $true)][int] $TargetRank
    )
    if ($XmlText.IndexOf($ElementNeedle, 0, [System.StringComparison]::Ordinal) -lt 0) {
        return $XmlText
    }
    $evaluator = {
        param($m)
        $curRank = Get-ConfigDumpCompatibilityModeRank -Mode ($m.Groups[2].Value.Trim())
        if ($curRank -gt $TargetRank -and $TargetRank -ge 0) {
            return ($m.Groups[1].Value + $TargetMode + $m.Groups[3].Value)
        }
        return $m.Value
    }.GetNewClosure()
    return $Regex.Replace($XmlText, $evaluator)
}

# Один план на целевую версию: имена к вырезанию, строки CompatibilityMode, скомпилированные regex.
# Get-ConfigDumpFormatProfileDefaults и карты PropertyMinVersion вызываются здесь, не на каждый файл.
function Get-ConfigDumpFormatConversionPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion
    )
    $ver = $DumpFormatVersion.Trim()
    if ([string]::IsNullOrWhiteSpace($ver)) {
        throw 'DumpFormatVersion is empty'
    }
    if (-not (Get-Variable -Name ConfigDumpFormatConversionPlanCache -Scope Script -ErrorAction SilentlyContinue) -or $null -eq $script:ConfigDumpFormatConversionPlanCache) {
        $script:ConfigDumpFormatConversionPlanCache = @{}
    }
    if ($script:ConfigDumpFormatConversionPlanCache.ContainsKey($ver)) {
        return $script:ConfigDumpFormatConversionPlanCache[$ver]
    }

    $compiled = [System.Text.RegularExpressions.RegexOptions]::Compiled
    $propMap = Get-ConfigDumpFormatPropertyMinVersionMap
    $mobileMap = Get-ConfigDumpFormatMobileFunctionalityMinVersionMap
    $profile = Get-ConfigDumpFormatProfileDefaults -DumpFormatVersion $ver

    $stripNames = New-Object 'System.Collections.Generic.List[string]'
    $propStrips = New-Object System.Collections.Generic.List[object]
    foreach ($prop in @($propMap.Keys)) {
        if (Test-ConfigDumpFormatVersionAtLeast -Current $ver -Minimum ([string]$propMap[$prop])) { continue }
        [void]$stripNames.Add([string]$prop)
        $escaped = [regex]::Escape([string]$prop)
        $rx = [regex]::new(
            "(?s)\r?\n?[ \t]*<(?:[A-Za-z0-9_]+:)?$escaped(?:\s[^>]*)?(?:/>|>.*?</(?:[A-Za-z0-9_]+:)?$escaped>)",
            $compiled
        )
        [void]$propStrips.Add([pscustomobject]@{ Name = [string]$prop; Regex = $rx })
    }

    $mobileStrips = New-Object System.Collections.Generic.List[object]
    foreach ($fn in @($mobileMap.Keys)) {
        if (Test-ConfigDumpFormatVersionAtLeast -Current $ver -Minimum ([string]$mobileMap[$fn])) { continue }
        [void]$stripNames.Add([string]$fn)
        $escaped = [regex]::Escape([string]$fn)
        $blockRx = [regex]::new(
            "(?s)\r?\n?[ \t]*<(?:[A-Za-z0-9_]+:)?functionality>\s*<(?:[A-Za-z0-9_]+:)?functionality>\s*$escaped\s*</(?:[A-Za-z0-9_]+:)?functionality>\s*<(?:[A-Za-z0-9_]+:)?use>[^<]*</(?:[A-Za-z0-9_]+:)?use>\s*</(?:[A-Za-z0-9_]+:)?functionality>",
            $compiled
        )
        $elemRx = [regex]::new(
            "(?s)\r?\n?[ \t]*<(?:[A-Za-z0-9_]+:)?$escaped(?:\s[^>]*)?(?:/>|>.*?</(?:[A-Za-z0-9_]+:)?$escaped>)",
            $compiled
        )
        [void]$mobileStrips.Add([pscustomobject]@{ Name = [string]$fn; BlockRegex = $blockRx; ElementRegex = $elemRx })
    }

    $compat = [string]$profile.CompatibilityMode
    $extCompat = [string]$profile.ConfigurationExtensionCompatibilityMode
    # Подсказка не совпадает с одной лишь <?xml version="1.0"?>.
    # Совпадает со штампом MetaDataObject/Form/ConfigDumpInfo/PredefinedData (любой version= кроме декларации),
    # с CompatibilityMode и с именами свойств/mobile, которые эта цель вырезает.
    $hintParts = New-Object System.Collections.Generic.List[string]
    [void]$hintParts.Add('(?<!<\?xml )\bversion="')
    [void]$hintParts.Add('<MetaDataObject\b[^>]*\bversion="')
    [void]$hintParts.Add('<ConfigDumpInfo\b[^>]*\bversion="')
    [void]$hintParts.Add('<PredefinedData\b[^>]*\bversion="')
    [void]$hintParts.Add('CompatibilityMode')
    foreach ($n in $stripNames) {
        [void]$hintParts.Add([regex]::Escape([string]$n))
    }
    if ($mobileStrips.Count -gt 0) {
        [void]$hintParts.Add('app:functionality')
    }

    $plan = [pscustomobject]@{
        DumpFormatVersion                       = $ver
        StripNames                              = $stripNames.ToArray()
        PropertyStrips                          = $propStrips.ToArray()
        MobileStrips                            = $mobileStrips.ToArray()
        CompatibilityMode                       = $compat
        ConfigurationExtensionCompatibilityMode = $extCompat
        CompatibilityModeRank                   = [int](Get-ConfigDumpCompatibilityModeRank -Mode $compat)
        ExtensionCompatibilityModeRank          = [int](Get-ConfigDumpCompatibilityModeRank -Mode $extCompat)
        ExtensionCompatRegex                    = [regex]::new('(?s)(<ConfigurationExtensionCompatibilityMode>)([^<]*)(</ConfigurationExtensionCompatibilityMode>)', $compiled)
        CompatRegex                             = [regex]::new('(?s)(<CompatibilityMode>)([^<]*)(</CompatibilityMode>)', $compiled)
        VersionRegex                            = [regex]::new('(?<!<\?xml )(\bversion=")([0-9]+(?:\.[0-9]+){1,2})(")', $compiled)
        HintRegex                               = [regex]::new(($hintParts -join '|'), $compiled)
    }
    $script:ConfigDumpFormatConversionPlanCache[$ver] = $plan
    return $plan
}

# Контракт convert/repair один с Python convert_xml_to_format_version.
# Расхождение PS↔Python ловит scripts/tools/ci_format_profile_smoke.py.
function Convert-ConfigDumpXmlToFormatVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $XmlText,
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion
    )
    $plan = Get-ConfigDumpFormatConversionPlan -DumpFormatVersion $DumpFormatVersion
    if (Test-ConfigDumpXmlAlreadyAtFormatPlan -XmlText $XmlText -Plan $plan) {
        return $XmlText
    }

    $text = $XmlText
    $cmp = [System.StringComparison]::Ordinal
    foreach ($strip in $plan.PropertyStrips) {
        if ($text.IndexOf([string]$strip.Name, 0, $cmp) -lt 0) { continue }
        $text = $strip.Regex.Replace($text, '')
    }
    foreach ($strip in $plan.MobileStrips) {
        if ($text.IndexOf([string]$strip.Name, 0, $cmp) -lt 0) { continue }
        $text = $strip.BlockRegex.Replace($text, '')
        if ($text.IndexOf([string]$strip.Name, 0, $cmp) -ge 0) {
            $text = $strip.ElementRegex.Replace($text, '')
        }
    }
    $text = Invoke-ConfigDumpCompatibilityModeReplace -XmlText $text -ElementNeedle '<ConfigurationExtensionCompatibilityMode>' -Regex $plan.ExtensionCompatRegex -TargetMode $plan.ConfigurationExtensionCompatibilityMode -TargetRank $plan.ExtensionCompatibilityModeRank
    $text = Invoke-ConfigDumpCompatibilityModeReplace -XmlText $text -ElementNeedle '<CompatibilityMode>' -Regex $plan.CompatRegex -TargetMode $plan.CompatibilityMode -TargetRank $plan.CompatibilityModeRank
    if ($text.IndexOf('version="', 0, $cmp) -ge 0) {
        $repl = '${1}' + $plan.DumpFormatVersion + '${3}'
        $text = $plan.VersionRegex.Replace($text, $repl)
    }
    return $text
}

function Resolve-ConfigDumpPartialFormatRepairPaths {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $DumpRootFull,
        [string[]] $Files = @(),
        [string] $ListFile = ''
    )
    $raw = New-Object System.Collections.Generic.List[string]
    foreach ($f in @($Files)) {
        if (-not [string]::IsNullOrWhiteSpace($f)) {
            [void]$raw.Add($f.Trim())
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($ListFile)) {
        if (-not (Test-Path -LiteralPath $ListFile -PathType Leaf)) {
            Write-ConfigDumpFormatRepairWarning ("Не найден файл списка для repair формата: {0}" -f $ListFile)
        }
        else {
            try {
                $enc = New-Object System.Text.UTF8Encoding $true
                foreach ($ln in [System.IO.File]::ReadAllLines($ListFile, $enc)) {
                    $t = $ln.Trim()
                    if ($t.Length -eq 0 -or $t.StartsWith('#')) { continue }
                    [void]$raw.Add($t)
                }
            }
            catch {
                Write-ConfigDumpFormatRepairWarning ("Не удалось прочитать список файлов для repair формата: {0}: {1}" -f $ListFile, $_.Exception.Message)
            }
        }
    }

    $result = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($item in $raw) {
        $t = $item.Trim().Trim('"')
        if ($t.Length -eq 0 -or $t.StartsWith('#')) { continue }
        $t = ($t -replace '/', '\')
        try {
            $candidate = $t
            if (-not [System.IO.Path]::IsPathRooted($candidate)) {
                $candidate = [System.IO.Path]::Combine($DumpRootFull, $candidate)
            }
            $full = [System.IO.Path]::GetFullPath($candidate)
        }
        catch {
            Write-ConfigDumpFormatRepairWarning ("Некорректный путь в списке repair формата: {0}: {1}" -f $item, $_.Exception.Message)
            continue
        }
        if (-not $full.EndsWith('.xml', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
            Write-ConfigDumpFormatRepairWarning ("Файл из списка частичной загрузки не найден, repair формата пропущен: {0}" -f $full)
            continue
        }
        if ($seen.Add($full)) {
            [void]$result.Add($full)
        }
    }
    return ,$result.ToArray()
}

function Repair-ConfigDumpTreeFormatVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $DumpRootFull,
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion,
        # Частичная загрузка: только эти XML, без обхода всего DumpRootFull.
        [switch] $Partial,
        [string[]] $Files = @(),
        [string] $ListFile = ''
    )
    $ver = $DumpFormatVersion.Trim()
    if ([string]::IsNullOrWhiteSpace($ver)) {
        return 0
    }
    $plan = Get-ConfigDumpFormatConversionPlan -DumpFormatVersion $ver
    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    $changed = 0

    $explicitList = [bool]$Partial
    if ($explicitList) {
        # Не оборачивать в @(): return ,$array иначе схлопывается в один элемент-массив.
        $fileSource = Resolve-ConfigDumpPartialFormatRepairPaths -DumpRootFull $DumpRootFull -Files $Files -ListFile $ListFile
        if ($null -eq $fileSource) { $fileSource = @() }
        elseif ($fileSource -is [string]) { $fileSource = @($fileSource) }
    }
    else {
        if (-not (Test-Path -LiteralPath $DumpRootFull -PathType Container)) {
            return 0
        }
        $fileSource = [System.IO.Directory]::EnumerateFiles($DumpRootFull, '*.xml', [System.IO.SearchOption]::AllDirectories)
    }

    foreach ($f in $fileSource) {
        $path = [string]$f
        if ([string]::IsNullOrWhiteSpace($path)) { continue }
        if ($explicitList) {
            if (-not [System.IO.Path]::IsPathRooted($path)) {
                try { $path = [System.IO.Path]::GetFullPath((Join-Path $DumpRootFull $path)) }
                catch {
                    Write-ConfigDumpFormatRepairWarning ("Некорректный путь repair формата: {0}: {1}" -f $f, $_.Exception.Message)
                    continue
                }
            }
            if (-not $path.EndsWith('.xml', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
                Write-ConfigDumpFormatRepairWarning ("Файл из списка частичной загрузки не найден, repair формата пропущен: {0}" -f $path)
                continue
            }
        }
        try {
            $raw = [System.IO.File]::ReadAllText($path)
        }
        catch {
            Write-ConfigDumpFormatRepairWarning ("Не удалось прочитать XML для приведения формата: {0}: {1}" -f $path, $_.Exception.Message)
            continue
        }
        if (-not $plan.HintRegex.IsMatch($raw)) { continue }
        $fixed = Convert-ConfigDumpXmlToFormatVersion -XmlText $raw -DumpFormatVersion $ver
        $fixedCmp = $fixed
        if ($fixedCmp -is [System.Management.Automation.PSObject]) {
            $base = $fixedCmp.PSObject.BaseObject
            if ($base -is [string]) { $fixedCmp = $base }
        }
        if ([object]::ReferenceEquals($fixedCmp, $raw) -or $fixedCmp.Equals($raw)) { continue }
        try {
            [System.IO.File]::WriteAllText($path, [string]$fixedCmp, $utf8Bom)
            $changed++
        }
        catch {
            Write-ConfigDumpFormatRepairWarning ("Не удалось записать XML после приведения формата: {0}: {1}" -f $path, $_.Exception.Message)
        }
    }
    return $changed
}
