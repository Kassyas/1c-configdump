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
