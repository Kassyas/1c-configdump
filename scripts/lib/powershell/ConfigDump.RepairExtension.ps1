# ConfigDump.RepairExtension — теги корня расширения для /LoadConfigFromFiles -Extension
# Ensures extension root Configuration.xml has required Properties tags for /LoadConfigFromFiles -Extension:
# ObjectBelonging Adopted, ConfigurationExtensionPurpose Customization, KeepMappingToExtendedConfigurationObjectsByIDs.
# Dot-source: . (Join-Path $PSScriptRoot 'Repair-ExtensionConfigurationRoot.ps1')

function Test-ShouldRepairExtensionConfigurationRoot {
    param(
        [Parameter(Mandatory = $true)]
        [string] $DumpRootFull,

        [Parameter(Mandatory = $false)]
        [AllowEmptyString()]
        [string] $ExtensionRootName = '',

        [switch] $AsConfigurationExtension
    )
    # Явный режим расширения (кастомный leaf / -ExtensionSourceDir).
    if ($AsConfigurationExtension) { return $true }
    # Пустой ExtensionRootName — не угадывать по дефолтному имени папки (как в Sync/Load).
    # Совпадение с именем каталога только если имя явно задано; иначе — по тегам в Configuration.xml.
    if (-not [string]::IsNullOrWhiteSpace($ExtensionRootName) -and
        ((Split-Path -Leaf $DumpRootFull) -eq $ExtensionRootName.Trim())) {
        return $true
    }
    $cfgPath = [System.IO.Path]::Combine($DumpRootFull, 'Configuration.xml')
    if (-not (Test-Path -LiteralPath $cfgPath)) { return $false }
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $head = [System.IO.File]::ReadAllText($cfgPath, $utf8)
    return ($head -match 'ConfigurationExtensionPurpose')
}

function Repair-ExtensionConfigurationRootObjectBelonging {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $DumpRootFull,
        [Parameter(Mandatory = $false)]
        [AllowEmptyString()]
        [string] $ExtensionRootName = '',
        [switch] $AsConfigurationExtension,
        [switch] $Quiet
    )
    if (-not (Test-ShouldRepairExtensionConfigurationRoot -DumpRootFull $DumpRootFull -ExtensionRootName $ExtensionRootName -AsConfigurationExtension:$AsConfigurationExtension)) { return $false }
    $cfgPath = [System.IO.Path]::Combine($DumpRootFull, 'Configuration.xml')
    if (-not (Test-Path -LiteralPath $cfgPath)) { return $false }
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $text = [System.IO.File]::ReadAllText($cfgPath, $utf8)
    $orig = $text
    $nl = [Environment]::NewLine
    $t3 = "`t`t`t"

    if ($text -notmatch '(?s)<Properties>\s*<ObjectBelonging>') {
        $rx = New-Object System.Text.RegularExpressions.Regex '(<Properties>)(\s*)(<Name>)', ([System.Text.RegularExpressions.RegexOptions]::Singleline)
        $m = $rx.Match($text)
        if ($m.Success) {
            $ins = $m.Groups[1].Value + $m.Groups[2].Value + $t3 + '<ObjectBelonging>Adopted</ObjectBelonging>' + $nl + $t3 + $m.Groups[3].Value
            $text = $text.Remove($m.Index, $m.Length).Insert($m.Index, $ins)
        }
    }
    else {
        $rxOb = New-Object System.Text.RegularExpressions.Regex '(<Properties>\s*<ObjectBelonging>)\s*[^<]+\s*(</ObjectBelonging>)', ([System.Text.RegularExpressions.RegexOptions]::Singleline)
        $text = $rxOb.Replace($text, '${1}Adopted${2}', 1)
    }

    if ($text -notmatch '<ConfigurationExtensionPurpose>') {
        $text = [regex]::Replace(
            $text,
            '(</Comment>)(\s*)',
            ('${1}${2}' + $t3 + '<ConfigurationExtensionPurpose>Customization</ConfigurationExtensionPurpose>' + $nl + $t3 + '<KeepMappingToExtendedConfigurationObjectsByIDs>true</KeepMappingToExtendedConfigurationObjectsByIDs>' + $nl),
            1
        )
    }
    if (($text -match '<ConfigurationExtensionPurpose>') -and ($text -notmatch '<KeepMappingToExtendedConfigurationObjectsByIDs>')) {
        $text = [regex]::Replace(
            $text,
            '(</ConfigurationExtensionPurpose>)(\s*)',
            ('${1}${2}' + $t3 + '<KeepMappingToExtendedConfigurationObjectsByIDs>true</KeepMappingToExtendedConfigurationObjectsByIDs>' + $nl),
            1
        )
    }

    if ($text -eq $orig) { return $false }
    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    [System.IO.File]::WriteAllText($cfgPath, $text, $utf8Bom)
    if (-not $Quiet) {
        Write-Host 'Repair-ExtensionConfigurationRoot: ensured extension tags in Configuration.xml.' -ForegroundColor Yellow
    }
    return $true
}
