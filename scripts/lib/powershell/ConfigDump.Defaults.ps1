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
