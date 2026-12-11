# План: golden dumps + XSD как источники истины

Сохранённая копия согласованного плана внедрения.

## Цель

- **Golden dumps** = генерация и дефолты  
- **XSD** = доп. валидация допустимости  
- **Конфликт** = golden + явный allowlist (как `SpeechToText`)

## Что уже сделано (этап 1)

1. Vendored `testdata/golden/format/2.13`…`2.20` из samples-1c-platform (`cf-empty-infobase`, `cf-bare-objects`, `cf-object-nodes`).
2. Vendored `third_party/xsd/2.13`…`2.20` из namespace-forest.
3. `scripts/tools/extract-format-profile.py` → `scripts/lib/format-profile.json`.
4. Allowlist: `scripts/lib/format-profile-allowlist.json`.
5. `ConfigDump.FormatProfile.ps1` и `configdump/layout.py` читают JSON.

## Что ещё осталось

1. При появлении 2.21 golden — убрать часть manual strip в allowlist в пользу extract.
2. При желании — расширить document-выборку (больше типов объектов) без ослабления allowlist.

## Как обновлять

См. [format-profile-sources.md](format-profile-sources.md).
