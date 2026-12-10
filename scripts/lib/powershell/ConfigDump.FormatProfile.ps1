# Профили формата XML-выгрузки 2.13–2.20 (+ strip свойств 2.21 при понижении).
# Эталон: пустые/голые выгрузки платформы (yellow-hammer/samples-1c-platform snapshots).
# Подключается из ConfigDump.Defaults.ps1.

function Get-ConfigDumpSupportedDumpFormatVersionRange {
    [CmdletBinding()]
    param()
    return @{ Min = '2.13'; Max = '2.20' }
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

# Свойство XML → минимальная версия формата.
function Get-ConfigDumpFormatPropertyMinVersionMap {
    [CmdletBinding()]
    param()
    return [ordered]@{
        # Subsystem
        'UseOneCommand' = '2.14'
        # Configuration.xml
        'DefaultReportAppearanceTemplate'  = '2.15'
        'DatabaseTablespacesUseMode'       = '2.16'
        'BinaryDataStorageMode'            = '2.16'
        'AllowedIncomingShareRequestTypes' = '2.17'
        'TypeReductionMode'                = '2.18'
        'BinaryDataBlockStorageUseMode'    = '2.19'
        'BinaryDataStorageLocationUse'     = '2.19'
        'AdditionalIndexes'                = '2.19'
        'LineNumberLength'                 = '2.20'
        # 2.21 (8.5) — вырезать при цели ≤2.20
        'AuxiliaryReportForm'                           = '2.21'
        'AuxiliaryReportVariantForm'                    = '2.21'
        'AuxiliaryReportSettingsForm'                   = '2.21'
        'AuxiliaryDynamicListSettingsForm'              = '2.21'
        'AuxiliaryDataHistoryChangeHistoryForm'         = '2.21'
        'AuxiliaryDataHistoryVersionDataForm'           = '2.21'
        'AuxiliaryDataHistoryVersionDifferencesForm'    = '2.21'
        'AuxiliaryCollaborationSystemUsersChoiceForm'   = '2.21'
        'MainClientApplicationWindowInterfaceVariant'   = '2.21'
        'ClientApplicationTheme'                        = '2.21'
        'ClientApplicationWindowsOpenVariant'           = '2.21'
        'Caption'                                       = '2.21'
        'ShortCaption'                                  = '2.21'
        'Version85InterfaceMigrationMode'               = '2.21'
        # 2.22+
        'DynamicDataRestructuringUseMode'               = '2.22'
    }
}

function Get-ConfigDumpFormatMobileFunctionalityMinVersionMap {
    [CmdletBinding()]
    param()
    return [ordered]@{
        'Videoconferences'                         = '2.15'
        'NFC'                                      = '2.16'
        'DocumentScanning'                         = '2.16'
        'SpeechToText'                             = '2.17'
        'Geofences'                                = '2.17'
        'IncomingShareRequests'                    = '2.17'
        'AllIncomingShareRequestsTypesProcessing'  = '2.17'
        'TextToSpeech'                             = '2.18'
    }
}

# Базовый список mobile (формат 2.13) + добавления по версиям.
function Get-ConfigDumpFormatMobileFunctionalitiesForVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $DumpFormatVersion
    )
    $list = New-Object 'System.Collections.Generic.List[string]'
    foreach ($n in @(
            'Biometrics', 'Location', 'BackgroundLocation', 'BluetoothPrinters', 'WiFiPrinters',
            'Contacts', 'Calendars', 'PushNotifications', 'LocalNotifications', 'InAppPurchases',
            'PersonalComputerFileExchange', 'Ads', 'NumberDialing', 'CallProcessing', 'CallLog',
            'AutoSendSMS', 'ReceiveSMS', 'SMSLog', 'Camera', 'Microphone', 'MusicLibrary',
            'PictureAndVideoLibraries', 'AudioPlaybackAndVibration', 'BackgroundAudioPlaybackAndVibration',
            'InstallPackages', 'OSBackup', 'ApplicationUsageStatistics', 'BarcodeScanning',
            'BackgroundAudioRecording', 'AllFilesAccess'
        )) {
        $list.Add($n) | Out-Null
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
    $names = Get-ConfigDumpFormatMobileFunctionalitiesForVersion -DumpFormatVersion $DumpFormatVersion
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("`t`t`t<UsedMobileApplicationFunctionalities>")
    foreach ($name in $names) {
        $use = if ($name -eq 'Biometrics' -or $name -eq 'OSBackup') { 'true' } else { 'false' }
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
    $compat = Get-ConfigDumpCompatibilityModeForFormatVersion -DumpFormatVersion $fmt
    return [pscustomobject]@{
        DumpFormatVersion                               = $fmt
        CompatibilityMode                               = $compat
        ConfigurationExtensionCompatibilityMode         = $compat
        InterfaceCompatibilityMode                      = 'Taxi'
        ModalityUseMode                                 = 'DontUse'
        SynchronousPlatformExtensionAndAddInCallUseMode = 'DontUse'
        DatabaseTablespacesUseMode                      = 'DontUse'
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

# Ранг CompatibilityMode для сравнения «новее цели».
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
        # На случай голого тега вне блока mobile.
        $text = Remove-ConfigDumpXmlElementsByLocalName -XmlText $text -LocalName $fn
    }

    # CompatibilityMode — только если текущее значение новее целевого профиля.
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
