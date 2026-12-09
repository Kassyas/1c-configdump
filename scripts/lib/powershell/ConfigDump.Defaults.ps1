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
