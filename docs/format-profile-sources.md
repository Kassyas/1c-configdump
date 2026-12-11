# Источники профиля формата XML-выгрузки

## Правило

| Источник | Роль |
|---|---|
| `testdata/golden/format/<ver>/` | Генерация и дефолты; min-version свойств и mobile |
| `third_party/xsd/<ver>/` | Доп. валидация допустимости (CI) |
| `scripts/lib/format-profile-allowlist.json` | Ручные overlay (2.21+ strip; свойства вне empty-IB) и исключения golden↔XSD |
| `scripts/lib/format-profile.json` | Сгенерированный артефакт; его читают PowerShell и Python |

При конфликте **побеждает golden**; исключение фиксируется в allowlist (пример: `SpeechToText`).

## Обновление профиля

1. Обновить XML в `testdata/golden` (см. `testdata/golden/ORIGIN.md`) и/или allowlist.
2. Запустить:

```powershell
py -3 scripts/tools/extract-format-profile.py
```

3. Проверить diff `scripts/lib/format-profile.json`.
4. Локальный CI smoke + XSD:

```powershell
py -3 scripts/tools/ci_format_profile_smoke.py
py -3 -m pip install lxml
py -3 scripts/tools/validate_dump_against_xsd.py --mode all
```

GitHub Actions: `.github/workflows/format-profile.yml` (extract `--check`, convert smoke, XSD schema/admissibility/document).

### XSD-слои

| Режим | Покрытие |
|---|---|
| `schema` | компиляция MDClasses для 2.13–2.20 |
| `admissibility` | имена свойств/mobile из `format-profile.json` есть в XSD (или exception) |
| `document` | **все** `MetaDataObject` в subsets `documentSubsets` (empty/bare/object-nodes) |

Парсер: `resolve_entities=False`, `no_network=True`.

Document-ошибки гасятся **только** через `exceptions[].messageSubstrings` (платформа↔XSD). Исключение `compatibilityModeEnumIncompleteInXsd` дополнительно проверяется явным сравнением golden `CompatibilityMode` с enum XSD. Новая ошибка вне catalog = fail CI.

## Структура golden

На каждую версию `2.13`…`2.20`:

- `cf-empty-infobase` — пустая ИБ (`Configuration.xml`, mobile, CompatibilityMode)
- `cf-bare-objects` — голые объекты (в т.ч. Subsystem / `UseOneCommand`)
- `cf-object-nodes` — узлы с дочерними элементами (`TypeReductionMode`, `LineNumberLength`, …)

Источник upstream: [yellow-hammer/samples-1c-platform](https://github.com/yellow-hammer/samples-1c-platform).
