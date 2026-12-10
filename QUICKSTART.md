# ConfigDump — быстрый старт

Подробности: [README.md](README.md).

## 0. Что нужно заранее

Этот toolkit **не** содержит выгрузку конфигурации. Перед циклом sync→load у вас уже должны быть:

1. **Git-репозиторий иерархической выгрузки** (`/DumpConfigToFiles`): в корне — `.git` и папка основной КФ (по умолчанию `Конфигурация`, опционально сосед `Расширение`).
2. **Пустой или рабочий DestRoot** — куда sync копирует фрагмент.
3. **Файловая ИБ** и путь к `1cv8.exe` (только для шага Load).
4. Платформа **8.3.20–8.3.27** (форматы XML **2.13–2.20**). Таблица и профили формата — в [README.md](README.md#платформа-1с-и-версия-формата-выгрузки).

Toolkit можно держать отдельно от репозитория выгрузки (`-RepoRoot`).

## 1. Что куда

| | Путь (пример) |
|---|---|
| Этот toolkit | `C:\tools\ConfigDump\scripts` |
| Git с выгрузкой 1С (`-RepoRoot`) | `C:\repos\MyConfigDump` (внутри папки `Конфигурация`, опционально `Расширение`) |
| Рабочий фрагмент (`-DestRoot`) | `D:\Work\ConfigDumpOut` |
| ИБ для загрузки | `C:\Bases\DemoBase` |
| `1cv8.exe` | найдите у себя в `C:\Program Files\1cv8\…\bin\1cv8.exe` |

## 2. Проверка

```powershell
$PSVersionTable.PSVersion   # 5.1
python --version            # 3.9+ (если «не найден» — полный путь: Sync `-Python`, Load `-PythonPath`)
git --version
```

## 3. Типовой цикл

```powershell
cd C:\tools\ConfigDump\scripts

.\Sync-ConfigDump.ps1 -Source WorkingTree `
    -RepoRoot "C:\repos\MyConfigDump" `
    -DestRoot "D:\Work\ConfigDumpOut"

.\Load-ConfigurationFromFiles.ps1 `
    -PathTo1C "C:\Program Files\1cv8\8.3\bin\1cv8.exe" `
    -InfobasePath "C:\Bases\DemoBase" `
    -SourceDir "D:\Work\ConfigDumpOut\Конфигурация"
```

Расширение подхватится само, если рядом с `SourceDir` есть непустая папка `Расширение`.

## 4. Окно вместо консоли

1. Скопируйте `scripts\lib\ui\user.settings.example.json` → `user.settings.json` и пропишите пути.
2. Запустите `Start-ConfigDumpUi.cmd` (или `.\Start-ConfigDumpUi.ps1`).
3. «Синхронизация из рабочей копии» → «Загрузка в конфигуратор».

## 5. Частые варианты

```powershell
# Только основная КФ, без расширения
.\Sync-ConfigDump.ps1 ... -ExtensionRootName ""
.\Load-ConfigurationFromFiles.ps1 ... -NoAutoExtension

# Другие имена папок в git (те же имена передайте в Load)
.\Sync-ConfigDump.ps1 ... -MainConfigRootName "MainCfg" -ExtensionRootName "MyExt"
.\Load-ConfigurationFromFiles.ps1 ... -MainConfigRootName "MainCfg" -ExtensionRootName "MyExt"
# Python CLI: --main-root / --extension-root= (пустое расширение — один токен)

# Полное дерево вместо инкремента
.\Sync-ConfigDump.ps1 -Mode FullTree -Source Commit -RepoRoot "..." -DestRoot "..."
```

## 6. Если не заводится

| Сообщение | Действие |
|---|---|
| `Укажите -RepoRoot` | Укажите git-репозиторий **выгрузки**, не папку toolkit |
| `python не найден` | Полный путь: `-Python` / `-PythonPath` |
| Расширение не грузится | Соседняя папка / `-ExtensionSourceDir`; не пустая; есть `Properties/Name` |
| Ошибка типов в конфигураторе | `-DepsGitFallback` при sync или смотрите журнал сессии в `%TEMP%\configdump-load-session.log` |
