# Профили формата XML-выгрузки 2.13–2.20 (+ strip свойств 2.21 при понижении).
# Источник истины: scripts/lib/format-profile.json (extract из testdata/golden + allowlist).
# Strip свойств и mobile — один обход стека тегов по правилам (родитель и владелец), не по голому local-name.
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

# format → минор платформы 8.3.N. Считает extract из supportedVersions; Defaults читает для 2.13+.
function Get-ConfigDumpPlatformMinorByFormatMap {
    [CmdletBinding()]
    param()
    $data = Get-ConfigDumpFormatProfileData
    $prop = $data.PSObject.Properties['platformMinorByFormat']
    if ($null -eq $prop -or $null -eq $prop.Value) {
        throw 'format-profile.json has no platformMinorByFormat (run scripts/tools/extract-format-profile.py)'
    }
    $map = @{}
    foreach ($p in $prop.Value.PSObject.Properties) {
        $map[[string]$p.Name] = [int]$p.Value
    }
    return $map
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

function Get-ConfigDumpFormatNamedMinVersionMap {
    param(
        [Parameter(Mandatory = $true)][string] $Key
    )
    $data = Get-ConfigDumpFormatProfileData
    $map = [ordered]@{}
    $prop = $data.PSObject.Properties[$Key]
    if ($null -ne $prop -and $null -ne $prop.Value) {
        foreach ($p in $prop.Value.PSObject.Properties) {
            $map[$p.Name] = [string]$p.Value
        }
    }
    if ($map.Count -eq 0) {
        throw ("format-profile.json {0} is missing or empty; refusing to treat every name as allowed (run scripts/tools/extract-format-profile.py)" -f $Key)
    }
    return $map
}

function Get-ConfigDumpFormatPropertyMinVersionMap {
    [CmdletBinding()]
    param()
    return (Get-ConfigDumpFormatNamedMinVersionMap -Key 'propertyMinVersion')
}

function Get-ConfigDumpFormatMobileFunctionalityMinVersionMap {
    [CmdletBinding()]
    param()
    return (Get-ConfigDumpFormatNamedMinVersionMap -Key 'mobileFunctionalityMinVersion')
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
    }
}

function Get-ConfigDumpAmbiguousStripNameSet {
    if ((Get-Variable -Name ConfigDumpAmbiguousStripNameSet -Scope Script -ErrorAction SilentlyContinue) -and $null -ne $script:ConfigDumpAmbiguousStripNameSet) {
        return $script:ConfigDumpAmbiguousStripNameSet
    }
    $data = Get-ConfigDumpFormatProfileData
    $prop = $data.PSObject.Properties['ambiguousPropertyNames']
    if ($null -eq $prop -or $null -eq $prop.Value) {
        throw 'format-profile.json has no ambiguousPropertyNames (run scripts/tools/extract-format-profile.py)'
    }
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    foreach ($item in @($prop.Value)) {
        $name = [string]$item
        if (-not [string]::IsNullOrEmpty($name)) {
            [void]$set.Add($name)
        }
    }
    $script:ConfigDumpAmbiguousStripNameSet = $set
    return $set
}

function Test-ConfigDumpAmbiguousStripName {
    param([AllowEmptyString()][string] $Name)
    if ([string]::IsNullOrEmpty($Name)) { return $false }
    return (Get-ConfigDumpAmbiguousStripNameSet).Contains($Name)
}

function Get-ConfigDumpJsonStringField {
    param($Node, [string] $FieldName)
    if ($null -eq $Node) { return '' }
    $prop = $Node.PSObject.Properties[$FieldName]
    if ($null -eq $prop -or $null -eq $prop.Value) { return '' }
    return [string]$prop.Value
}

function Test-ConfigDumpXmlNameContinue {
    param([char] $Ch)
    $code = [int]$Ch
    if ($code -ge 128) { return $false }
    if ($code -ge 48 -and $code -le 57) { return $true }
    if ($code -ge 65 -and $code -le 90) { return $true }
    if ($code -ge 97 -and $code -le 122) { return $true }
    return ($code -eq 95)
}

function Test-ConfigDumpTextAt {
    param(
        [AllowEmptyString()][string] $Text,
        [int] $Index,
        [string] $Prefix
    )
    if ($Index -lt 0 -or ($Index + $Prefix.Length) -gt $Text.Length) { return $false }
    return [string]::CompareOrdinal($Text, $Index, $Prefix, 0, $Prefix.Length) -eq 0
}

function Test-ConfigDumpOpenTagPresent {
    param(
        [AllowEmptyString()][string] $XmlText,
        [AllowEmptyString()][string] $LocalName
    )
    if ([string]::IsNullOrEmpty($LocalName)) { return $false }
    $cmp = [System.StringComparison]::Ordinal
    if ($XmlText.IndexOf($LocalName, 0, $cmp) -lt 0) { return $false }
    foreach ($prefix in @('<', ':')) {
        $needle = $prefix + $LocalName
        $from = 0
        while (($i = $XmlText.IndexOf($needle, $from, $cmp)) -ge 0) {
            $end = $i + $needle.Length
            if ($end -ge $XmlText.Length -or -not (Test-ConfigDumpXmlNameContinue -Ch $XmlText[$end])) {
                return $true
            }
            $from = $i + 1
        }
    }
    return $false
}

function Get-ConfigDumpMarkupSkipEnd {
    param(
        [AllowEmptyString()][string] $Text,
        [int] $Index
    )
    $cmp = [System.StringComparison]::Ordinal
    if (Test-ConfigDumpTextAt -Text $Text -Index $Index -Prefix '<!--') {
        $end = $Text.IndexOf('-->', $Index + 4, $cmp)
        if ($end -lt 0) { return $Text.Length }
        return ($end + 3)
    }
    if (Test-ConfigDumpTextAt -Text $Text -Index $Index -Prefix '<![CDATA[') {
        $end = $Text.IndexOf(']]>', $Index + 9, $cmp)
        if ($end -lt 0) { return $Text.Length }
        return ($end + 3)
    }
    if (Test-ConfigDumpTextAt -Text $Text -Index $Index -Prefix '<?') {
        $end = $Text.IndexOf('?>', $Index + 2, $cmp)
        if ($end -lt 0) { return $Text.Length }
        return ($end + 2)
    }
    if (Test-ConfigDumpTextAt -Text $Text -Index $Index -Prefix '<!') {
        $end = $Text.IndexOf('>', $Index + 2, $cmp)
        if ($end -lt 0) { return $Text.Length }
        return ($end + 1)
    }
    return -1
}

function Get-ConfigDumpExpandedElementStart {
    param(
        [Parameter(Mandatory = $true)][string] $Text,
        [Parameter(Mandatory = $true)][int] $Start
    )
    $i = $Start
    while ($i -gt 0) {
        $ch = $Text[$i - 1]
        if ($ch -ne ' ' -and $ch -ne "`t") { break }
        $i--
    }
    if ($i -gt 0 -and $Text[$i - 1] -eq "`n") {
        $i--
        if ($i -gt 0 -and $Text[$i - 1] -eq "`r") { $i-- }
    }
    elseif ($i -gt 0 -and $Text[$i - 1] -eq "`r") {
        $i--
    }
    return $i
}

function Join-ConfigDumpTextWithoutSpans {
    param(
        [Parameter(Mandatory = $true)][string] $Text,
        [Parameter(Mandatory = $true)] $Spans
    )
    if ($null -eq $Spans -or $Spans.Count -eq 0) { return $Text }
    $ordered = @($Spans | Sort-Object { $_[0] }, { $_[1] })
    $merged = New-Object System.Collections.Generic.List[object]
    foreach ($span in $ordered) {
        $start = [int]$span[0]
        $end = [int]$span[1]
        if ($end -lt $start) { continue }
        if ($start -lt 0) { $start = 0 }
        if ($merged.Count -gt 0 -and $start -le [int]$merged[$merged.Count - 1][1]) {
            if ($end -gt [int]$merged[$merged.Count - 1][1]) {
                $merged[$merged.Count - 1][1] = $end
            }
        }
        else {
            $pair = New-Object int[] 2
            $pair[0] = $start
            $pair[1] = $end
            [void]$merged.Add($pair)
        }
    }
    $sb = New-Object System.Text.StringBuilder
    $cursor = 0
    foreach ($span in $merged) {
        $start = [int]$span[0]
        $end = [int]$span[1]
        if ($start -gt $cursor) {
            [void]$sb.Append($Text.Substring($cursor, $start - $cursor))
        }
        if ($end -gt $cursor) { $cursor = $end }
    }
    if ($cursor -lt $Text.Length) {
        [void]$sb.Append($Text.Substring($cursor))
    }
    $new = $sb.ToString()
    if ([string]::Equals($new, $Text, [System.StringComparison]::Ordinal)) { return $Text }
    return $new
}

function Test-ConfigDumpScopedPropertyRule {
    param(
        [AllowEmptyString()][string] $LocalName,
        [Parameter(Mandatory = $true)] $Stack,
        [Parameter(Mandatory = $true)] $RulesByName
    )
    if ($Stack.Count -eq 0 -or -not $RulesByName.ContainsKey($LocalName)) { return $false }
    $opts = $RulesByName[$LocalName]
    $parent = [string]$Stack[$Stack.Count - 1][0]
    $cmp = [System.StringComparison]::Ordinal
    $ancestors = $null
    foreach ($opt in $opts) {
        $parentName = [string]$opt.ParentLocalName
        if ([string]::IsNullOrEmpty($parentName)) { continue }
        if (-not [string]::Equals($parentName, $parent, $cmp)) { continue }
        $owner = [string]$opt.OwnerLocalName
        if ([string]::IsNullOrEmpty($owner)) { return $true }
        if ($null -eq $ancestors) {
            $ancestors = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
            foreach ($frame in $Stack) { [void]$ancestors.Add([string]$frame[0]) }
        }
        if ($ancestors.Contains($owner)) { return $true }
    }
    return $false
}

# Совпадает с _TAG_RE в layout.py (именованные группы в синтаксисе .NET).
function Get-ConfigDumpXmlTagRegex {
    $pattern = @'
<(?<slash>/)?(?<name>(?:[A-Za-z0-9_]+:)?[A-Za-z_][A-Za-z0-9_]*)(?<rest>(?:"[^"]*"|'[^']*'|[^"'/>])*)(?<self>/)?>
'@
    return [regex]::new($pattern.Trim(), [System.Text.RegularExpressions.RegexOptions]::Compiled)
}

function Test-ConfigDumpLookupNameHit {
    param(
        [AllowEmptyString()][string] $XmlText,
        $Lookup
    )
    if ($null -eq $Lookup -or $Lookup.Count -eq 0 -or [string]::IsNullOrEmpty($XmlText)) { return $false }
    $cmp = [System.StringComparison]::Ordinal
    foreach ($name in $Lookup.Keys) {
        if ($XmlText.IndexOf([string]$name, 0, $cmp) -ge 0) { return $true }
    }
    return $false
}

# Словарь правил плана: не пересобирать его на каждый файл.
function New-ConfigDumpScopeRuleLookup {
    param($Rules)
    $lookup = New-Object 'System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[object]]' ([System.StringComparer]::Ordinal)
    foreach ($rule in @($Rules)) {
        if ($null -eq $rule) { continue }
        $name = [string]$rule.Name
        $parent = [string]$rule.ParentLocalName
        if ([string]::IsNullOrEmpty($name) -or [string]::IsNullOrEmpty($parent)) { continue }
        if ((Test-ConfigDumpAmbiguousStripName -Name $name) -and [string]::IsNullOrEmpty([string]$rule.OwnerLocalName)) { continue }
        if (-not $lookup.ContainsKey($name)) {
            $lookup[$name] = New-Object System.Collections.Generic.List[object]
        }
        [void]$lookup[$name].Add($rule)
    }
    return ,$lookup
}

# Плоский список (имя, родитель, владелец) для раннего выхода без вызова на каждое правило.
function New-ConfigDumpStripProbeList {
    param($Lookup)
    $probes = New-Object System.Collections.Generic.List[object]
    if ($null -ne $Lookup) {
        foreach ($name in $Lookup.Keys) {
            foreach ($rule in $Lookup[[string]$name]) {
                $probe = New-Object string[] 3
                $probe[0] = [string]$name
                $probe[1] = [string]$rule.ParentLocalName
                $probe[2] = [string]$rule.OwnerLocalName
                [void]$probes.Add($probe)
            }
        }
    }
    return ,$probes
}

function Remove-ConfigDumpScopedElements {
    param(
        [AllowEmptyString()][string] $XmlText,
        $PropertyLookup,
        $MobileLookup,
        [Parameter(Mandatory = $true)][regex] $TagRegex
    )
    if ([string]::IsNullOrEmpty($XmlText)) { return $XmlText }
    $propActive = Test-ConfigDumpLookupNameHit -XmlText $XmlText -Lookup $PropertyLookup
    $mobileActive = Test-ConfigDumpLookupNameHit -XmlText $XmlText -Lookup $MobileLookup
    if (-not $propActive -and -not $mobileActive) { return $XmlText }

    $cmp = [System.StringComparison]::Ordinal
    $stack = New-Object System.Collections.Generic.List[object]
    $spans = New-Object System.Collections.Generic.List[object]
    $i = 0
    $n = $XmlText.Length
    while ($i -lt $n) {
        $lt = $XmlText.IndexOf('<', $i, $cmp)
        if ($lt -lt 0) { break }
        $skip = Get-ConfigDumpMarkupSkipEnd -Text $XmlText -Index $lt
        if ($skip -ge 0) { $i = $skip; continue }
        $m = $TagRegex.Match($XmlText, $lt)
        if (-not $m.Success -or $m.Index -ne $lt) { $i = $lt + 1; continue }
        $raw = $m.Groups['name'].Value
        $colon = $raw.LastIndexOf([char]':')
        $local = if ($colon -ge 0) { $raw.Substring($colon + 1) } else { $raw }
        $isClose = $m.Groups['slash'].Success -and $m.Groups['slash'].Length -gt 0
        $isSelf = $m.Groups['self'].Success -and $m.Groups['self'].Length -gt 0
        $end = $m.Index + $m.Length
        if ($isClose) {
            if ($stack.Count -gt 0 -and [string]::Equals([string]$stack[$stack.Count - 1][0], $local, $cmp)) {
                $frame = $stack[$stack.Count - 1]
                $stack.RemoveAt($stack.Count - 1)
                if ($mobileActive -and $stack.Count -gt 0 -and [string]::Equals($local, [string]$stack[$stack.Count - 1][0], $cmp)) {
                    $openEnd = [int]$frame[3]
                    if ($m.Index -ge $openEnd) {
                        $inner = $XmlText.Substring($openEnd, $m.Index - $openEnd)
                        if (-not $inner.Contains('<')) {
                            $key = $inner.Trim()
                            if (-not [string]::IsNullOrEmpty($key) -and (Test-ConfigDumpScopedPropertyRule -LocalName $key -Stack $stack -RulesByName $MobileLookup)) {
                                $parentIndex = $stack.Count - 1
                                $parent = $stack[$parentIndex]
                                $updated = New-Object object[] 4
                                $updated[0] = $parent[0]
                                $updated[1] = $parent[1]
                                $updated[2] = $true
                                $updated[3] = $parent[3]
                                $stack[$parentIndex] = $updated
                            }
                        }
                    }
                }
                if ($frame[2]) {
                    $pair = New-Object int[] 2
                    $pair[0] = (Get-ConfigDumpExpandedElementStart -Text $XmlText -Start ([int]$frame[1]))
                    $pair[1] = $end
                    [void]$spans.Add($pair)
                }
            }
            $i = $end
            continue
        }
        $remove = $false
        if ($propActive) {
            $remove = Test-ConfigDumpScopedPropertyRule -LocalName $local -Stack $stack -RulesByName $PropertyLookup
        }
        if ($isSelf) {
            if ($remove) {
                $pair = New-Object int[] 2
                $pair[0] = (Get-ConfigDumpExpandedElementStart -Text $XmlText -Start $m.Index)
                $pair[1] = $end
                [void]$spans.Add($pair)
            }
        }
        else {
            $frame = New-Object object[] 4
            $frame[0] = $local
            $frame[1] = $m.Index
            $frame[2] = [bool]$remove
            $frame[3] = $end
            [void]$stack.Add($frame)
        }
        $i = $end
    }
    return (Join-ConfigDumpTextWithoutSpans -Text $XmlText -Spans $spans)
}

function Get-ConfigDumpFormatStripRuleList {
    param(
        [Parameter(Mandatory = $true)][string] $Key
    )
    $data = Get-ConfigDumpFormatProfileData
    $prop = $data.PSObject.Properties[$Key]
    if ($null -eq $prop -or $null -eq $prop.Value) {
        throw ("format-profile.json has no {0} (run scripts/tools/extract-format-profile.py)" -f $Key)
    }
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($node in @($prop.Value)) {
        if ($null -eq $node) { continue }
        $name = Get-ConfigDumpJsonStringField -Node $node -FieldName 'name'
        $min = Get-ConfigDumpJsonStringField -Node $node -FieldName 'minVersion'
        $parent = Get-ConfigDumpJsonStringField -Node $node -FieldName 'parentLocalName'
        $owner = Get-ConfigDumpJsonStringField -Node $node -FieldName 'ownerLocalName'
        $role = Get-ConfigDumpJsonStringField -Node $node -FieldName 'role'
        if ([string]::IsNullOrEmpty($name) -or [string]::IsNullOrEmpty($parent)) { continue }
        if ((Test-ConfigDumpAmbiguousStripName -Name $name) -and [string]::IsNullOrEmpty($owner)) { continue }
        [void]$list.Add([pscustomobject]@{
            Name            = $name
            MinVersion      = $min
            ParentLocalName = $parent
            OwnerLocalName  = $owner
            Role            = $role
        })
    }
    return ,$list.ToArray()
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
    # Все имена плана — один проход, без вызова на каждое правило.
    $cmp = [System.StringComparison]::Ordinal
    $batches = New-Object object[] 2
    $batches[0] = $Plan.PropertyStripProbes
    $batches[1] = $Plan.MobileStripProbes
    foreach ($probes in $batches) {
        if ($null -eq $probes -or $probes.Count -eq 0) { continue }
        $count = $probes.Count
        for ($pi = 0; $pi -lt $count; $pi++) {
            $probe = $probes[$pi]
            $name = $probe[0]
            if ($XmlText.IndexOf($name, 0, $cmp) -lt 0) { continue }
            $parent = $probe[1]
            if ([string]::IsNullOrEmpty($parent)) { continue }
            if (-not (Test-ConfigDumpOpenTagPresent -XmlText $XmlText -LocalName $parent)) { continue }
            $owner = $probe[2]
            if (-not [string]::IsNullOrEmpty($owner) -and -not (Test-ConfigDumpOpenTagPresent -XmlText $XmlText -LocalName $owner)) { continue }
            return $false
        }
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
    $profile = Get-ConfigDumpFormatProfileDefaults -DumpFormatVersion $ver

    $stripNames = New-Object 'System.Collections.Generic.List[string]'
    $propStrips = New-Object System.Collections.Generic.List[object]
    # return ,$array — присваивание, иначе @(pipeline) склеивает правила в один объект.
    $propertyRules = Get-ConfigDumpFormatStripRuleList -Key 'propertyStripRules'
    foreach ($rule in @($propertyRules)) {
        if ($null -eq $rule) { continue }
        if ([string]::IsNullOrEmpty([string]$rule.MinVersion)) { continue }
        if (Test-ConfigDumpFormatVersionAtLeast -Current $ver -Minimum ([string]$rule.MinVersion)) { continue }
        [void]$stripNames.Add([string]$rule.Name)
        [void]$propStrips.Add($rule)
    }

    $mobileStrips = New-Object System.Collections.Generic.List[object]
    $mobileRules = Get-ConfigDumpFormatStripRuleList -Key 'mobileStripRules'
    foreach ($rule in @($mobileRules)) {
        if ($null -eq $rule) { continue }
        if ([string]::IsNullOrEmpty([string]$rule.MinVersion)) { continue }
        if (Test-ConfigDumpFormatVersionAtLeast -Current $ver -Minimum ([string]$rule.MinVersion)) { continue }
        [void]$stripNames.Add([string]$rule.Name)
        [void]$mobileStrips.Add($rule)
    }
    # @() на generic List в Windows PowerShell 5.1 кидает ArgumentException, поэтому массив.
    $propertyLookup = New-ConfigDumpScopeRuleLookup -Rules ($propStrips.ToArray())
    $mobileLookup = New-ConfigDumpScopeRuleLookup -Rules ($mobileStrips.ToArray())
    $propertyProbes = New-ConfigDumpStripProbeList -Lookup $propertyLookup
    $mobileProbes = New-ConfigDumpStripProbeList -Lookup $mobileLookup

    $compat = [string]$profile.CompatibilityMode
    $extCompat = [string]$profile.ConfigurationExtensionCompatibilityMode
    # Hint — грубый предфильтр Repair (голые имена). Само вырезание требует родителя/владельца.
    # Подсказка не совпадает с одной лишь <?xml version="1.0"?>.
    $hintParts = New-Object System.Collections.Generic.List[string]
    [void]$hintParts.Add('(?<!<\?xml )\bversion="')
    [void]$hintParts.Add('<MetaDataObject\b[^>]*\bversion="')
    [void]$hintParts.Add('<ConfigDumpInfo\b[^>]*\bversion="')
    [void]$hintParts.Add('<PredefinedData\b[^>]*\bversion="')
    [void]$hintParts.Add('CompatibilityMode')
    foreach ($n in $stripNames) {
        [void]$hintParts.Add([regex]::Escape([string]$n))
    }
    if ($mobileLookup.Count -gt 0) {
        [void]$hintParts.Add('app:functionality')
    }

    $plan = [pscustomobject]@{
        DumpFormatVersion                       = $ver
        StripNames                              = $stripNames.ToArray()
        PropertyRulesByName                     = $propertyLookup
        MobileRulesByName                       = $mobileLookup
        PropertyStripProbes                     = $propertyProbes
        MobileStripProbes                       = $mobileProbes
        TagRegex                                = (Get-ConfigDumpXmlTagRegex)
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

    $text = Remove-ConfigDumpScopedElements -XmlText $XmlText -PropertyLookup $plan.PropertyRulesByName -MobileLookup $plan.MobileRulesByName -TagRegex $plan.TagRegex
    $cmp = [System.StringComparison]::Ordinal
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
