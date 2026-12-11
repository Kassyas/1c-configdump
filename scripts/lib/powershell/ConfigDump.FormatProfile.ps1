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
        if ($defaultsNode.InterfaceCompatibilityMode) { $interfaceCompat = [string]$defaultsNode.InterfaceCompatibilityMode }
        if ($defaultsNode.ModalityUseMode) { $modality = [string]$defaultsNode.ModalityUseMode }
        if ($defaultsNode.SynchronousPlatformExtensionAndAddInCallUseMode) {
            $syncCall = [string]$defaultsNode.SynchronousPlatformExtensionAndAddInCallUseMode
        }
        if ($defaultsNode.DatabaseTablespacesUseMode) { $dbTables = [string]$defaultsNode.DatabaseTablespacesUseMode }
        if ($defaultsNode.CompatibilityMode) { $compat = [string]$defaultsNode.CompatibilityMode }
        if ($defaultsNode.ConfigurationExtensionCompatibilityMode) {
            $extCompat = [string]$defaultsNode.ConfigurationExtensionCompatibilityMode
        }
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

function Convert-ConfigDumpXmlToFormatVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $XmlText,
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion
    )
    $text = $XmlText
    $ver = $DumpFormatVersion.Trim()
    $profile = Get-ConfigDumpFormatProfileDefaults -DumpFormatVersion $ver

    foreach ($prop in (Get-ConfigDumpFormatPropertyMinVersionMap).Keys) {
        if (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $ver -PropertyName $prop) {
            continue
        }
        $text = Remove-ConfigDumpXmlElementsByLocalName -XmlText $text -LocalName $prop
    }

    foreach ($fn in (Get-ConfigDumpFormatMobileFunctionalityMinVersionMap).Keys) {
        if (Test-ConfigDumpFormatAllowsMobileFunctionality -DumpFormatVersion $ver -FunctionalityName $fn) {
            continue
        }
        $text = Remove-ConfigDumpMobileFunctionalityBlock -XmlText $text -FunctionalityName $fn
        $text = Remove-ConfigDumpXmlElementsByLocalName -XmlText $text -LocalName $fn
    }

    $text = Update-ConfigDumpCompatibilityModeElementIfNewer -XmlText $text -ElementLocalName 'ConfigurationExtensionCompatibilityMode' -TargetMode ([string]$profile.ConfigurationExtensionCompatibilityMode)
    $text = Update-ConfigDumpCompatibilityModeElementIfNewer -XmlText $text -ElementLocalName 'CompatibilityMode' -TargetMode ([string]$profile.CompatibilityMode)

    $text = [regex]::Replace(
        $text,
        '(?<!<\?xml )(\bversion=")([0-9]+(?:\.[0-9]+){1,2})(")',
        ('${1}' + $ver + '${3}')
    )
    return $text
}

function Repair-ConfigDumpTreeFormatVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $DumpRootFull,
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion
    )
    $ver = $DumpFormatVersion.Trim()
    if ([string]::IsNullOrWhiteSpace($ver)) {
        return 0
    }
    if (-not (Test-Path -LiteralPath $DumpRootFull -PathType Container)) {
        return 0
    }
    $changed = 0
    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    $hint = 'version="|TypeReductionMode|LineNumberLength|UseOneCommand|DefaultReportAppearanceTemplate|AllowedIncomingShareRequestTypes|DatabaseTablespacesUseMode|BinaryData|AdditionalIndexes|TextToSpeech|Videoconferences|CompatibilityMode|ConfigurationExtensionCompatibilityMode|Version85|ClientApplicationTheme|Auxiliary|app:functionality'
    foreach ($f in [System.IO.Directory]::EnumerateFiles($DumpRootFull, '*.xml', [System.IO.SearchOption]::AllDirectories)) {
        try {
            $raw = [System.IO.File]::ReadAllText($f)
        }
        catch {
            continue
        }
        if ($raw -notmatch $hint) {
            continue
        }
        $fixed = Convert-ConfigDumpXmlToFormatVersion -XmlText $raw -DumpFormatVersion $ver
        if ($fixed -ne $raw) {
            [System.IO.File]::WriteAllText($f, $fixed, $utf8Bom)
            $changed++
        }
    }
    return $changed
}
