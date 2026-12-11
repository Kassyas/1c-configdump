# Источники профиля формата XML-выгрузки

## Правило

| Источник | Роль |
|---|---|
| `testdata/golden/format/<ver>/` | Генерация и дефолты; min-version свойств и mobile |
| `third_party/xsd/<ver>/` | Доп. валидация допустимости (CI) |
| `scripts/lib/format-profile-allowlist.json` | Ручные overlay (2.21+ strip; свойства вне empty-IB) и исключения golden↔XSD |
| `scripts/lib/format-profile.json` | Сгенерированный артефакт; его читают PowerShell и Python. Исключения XSD в него не копируются |

При конфликте **побеждает golden**; исключение фиксируется в allowlist (пример: `SpeechToText`).

## Реестр версий

Единственный перечень поддерживаемых форматов — `supportedVersions` в allowlist. Extract копирует его в `format-profile.json` и из этого списка считает `supportedRange` и `platformMinorByFormat`: для формата `2.N` минор платформы 8.3 равен `N + 7` (2.13 → 20, 2.20 → 27). `ConfigDump.Defaults.ps1` для этих версий читает карту из профиля. Форматы ниже 2.13 в профиль не входят и остаются захардкожены в Defaults; формат 2.21+ (платформа 8.5) туда же не выводится.

Объектные теги вне `Configuration.xml`, которые extract берёт в профиль, задаются `trackedObjectTags` в allowlist.

## Область strip

`propertyMinVersion` и `mobileFunctionalityMinVersion` — карты «имя → минимальная версия» для гейтов генерации. Понижение формата читает `propertyStripRules` и `mobileStripRules`: у правила есть `role` и `parentLocalName`. Свойство конфигурации дополнительно имеет `ownerLocalName` = `Configuration`.

| Роль | Что снимается |
|---|---|
| `configurationProperty` | прямой ребёнок `Properties` внутри `Configuration` |
| `objectProperty` | прямой ребёнок указанного родителя (`Properties`, `StandardAttribute`, …) |
| `mobileFunctionality` | блок `functionality` / `use`, не одноимённый элемент в другом месте |

`Caption`, `ShortCaption` и `ClientApplicationTheme` не попадают в глобальный список: без `ownerLocalName` extract их не выпускает. Одноимённый элемент под другим родителем остаётся, штамп `version` обновляется как раньше.

Ручные свойства allowlist по умолчанию берут `manualPropertyScope` (свойство конфигурации). Другой родитель задаётся в `propertyScope` (`TypeReductionMode` ещё и под `StandardAttribute`; `AdditionalIndexes` и `BinaryDataStorageLocationUse` — свойства объекта).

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
| `admissibility` | имя из `propertyMinVersion` / `mobileFunctionalityMinVersion` есть в XSD **этой** min-version (новее последнего пакета схем пропускается; базовый mobile-список — в XSD самой ранней версии; иначе exception) |
| `document` | **все** `MetaDataObject` в subsets `documentSubsets` (empty/bare/object-nodes) |

Парсер: `resolve_entities=False`, `no_network=True`.

Document-ошибки гасятся **только** через `exceptions[].messageSubstrings` (платформа↔XSD). Исключение `compatibilityModeEnumIncompleteInXsd` проверяется сравнением golden `CompatibilityMode` с enum XSD и не добавляет подстроку, которая глушила бы любую ошибку этого элемента. Новая ошибка вне catalog = fail CI.

## Структура golden

На каждую версию `2.13`…`2.20`:

- `cf-empty-infobase` — пустая ИБ (`Configuration.xml`, mobile, CompatibilityMode)
- `cf-bare-objects` — голые объекты (в т.ч. Subsystem / `UseOneCommand`)
- `cf-object-nodes` — узлы с дочерними элементами (`TypeReductionMode`, `LineNumberLength`, …)

Источник upstream: [yellow-hammer/samples-1c-platform](https://github.com/yellow-hammer/samples-1c-platform).
