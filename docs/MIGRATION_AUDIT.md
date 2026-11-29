# MIGRATION.md — Self-Audit (TASK-002)

Объект аудита: `dsa/MIGRATION.md`. Методы: чтение исходников, grep/find/wc/diff, git status.
Дата: 2026-11-29. Аудитор: Koda (AI), автоматизированные проверки — скрипт
`scripts/audit-migration-docs.sh` (в репозитории, если добавлен коммитом `test:`).

## Итог

**USLIVNO PASS с оговорками.** Все пути/файлы/скрипты из MIGRATION.md существуют и проверены;
решения подтверждены кодом либо явно помечены UNVERIFIED; расхождения с первоначальной таблицей
зафиксированы в §F ниже. Ни один исходный репозиторий не изменён (доказательства в §G).

---

## A. Полнота исходников

| Утверждение MIGRATION.md | Как проверено | Результат |
|---|---|---|
| darkStore: 47 файлов, package.json отсутствует | `find . -type f \| grep -v .git \| wc -l`; `ls package.json` | PASS (47; no such file) |
| `chrome-extension/*`: manifest(38), background(185), bridge(399), history(122), inject(70), popup.js(180), superset-core(167) | `wc -l chrome-extension/*.js` | PASS (строки совпадают; для manifest.json число строк не заявлялось — убрано) |
| Дублирование core/history: корень === extension | `diff superset-core.js chrome-extension/superset-core.js` → IDENTICAL; то же history | PASS |
| ID dashboard 977 / datasource 3035 / slice 20403 | чтение `superset-core.js` (константы BASE/DASHBOARD_ID/DATASOURCE_ID/SLICE_ID) | PASS |
| DDS: 214 TS-файлов в src, 95 файлов в forecasting, 16875 строк | find + wc (см. методы в §2.2 документа) | PASS |
| 26 тестовых файлов tests/, 3 теста tests/server | `find tests -name "*.test.ts" \| wc -l`; листинг | PASS |
| scripts forecast:*, phase1-4:*, api:start, ui:* | чтение package.json | PASS |
| hono ^4.13.21 dependency | чтение package.json | PASS |
| data/ отсутствует, *.sqlite в .gitignore | `ls data/` (пусто/нет); grep .gitignore | PASS |
| reports/ закоммичены (stage-3.2/3.3/3.4.x JSON, har-sync-audit) | find + git ls-files косвенно (файлы на диске, tree чистая) | PASS |
| Целевые пути dsa (`packages/`, `src/catalog/`, …) | это ПЛАНИРУЕМЫЕ пути, существующих файлов не предполагается | N/A (корректно) |
| Ссылки на несуществующие файлы | скан путей из документа против find (см. §H автопроверки) | PASS после правок (исходная правка: уточнить что `tools/fetch-darkstore-aggregates*` существует — проверено: файлы есть в tools/) |

Замечание A1: в §3 matrix упоминались «har-chartdata.json» как fixtures-источник — файл
подтверждён: `reports/har-sync-audit/har-chartdata.json` существует. PASS.

## B. Доказательность решений

| Компонент | Файлы-основания | Тесты (наличие/отсутствие) | Зависимости перечислены | Решение объяснено | Статус |
|---|---|---|---|---|---|
| Extension REFACTOR | все 6 js + manifest прочитаны | отсутствие тестов заявлено и подтверждено (find *.test.* пуст) | core-copies, браузерные API, домены | да (§4.1) | VERIFIED |
| Superset Core REFACTOR | весь файл прочитан, свойства функций зафиксированы | юнит-тестов нет; cjs-скрипты названы | потребители через grep имён функций | да | VERIFIED |
| Catalog REFACTOR | store.ts, catalog-sync.ts, sqlite-readonly.test.ts прочитаны; 27 читателей catalog.sqlite перечислены grep'ом | тест readonly существует, условность без БД отмечена | config/superset/utils связи указаны | да; dss_id помечен **UNVERIFIED→REJECTED** (носителя термина не найдено) | VERIFIED |
| Hono API REUSE+EXTENSION | index/app/routes/api/sources/read-models прочитаны полностью | tests/server 3 файла существуют | связь read-models→forecasting/shadow обнаружена и учтена | да | VERIFIED |
| Canonical REUSE+RELOCATE | все 9 модулей + cli/canonical.ts; внешние импорты перечислены grep'ом | canonical-dataset.test.ts существует | profiling/semantics связи зафиксированы | гипотеза packages/* опровергнута аргументом о 3 утилитах; выбран src/canonical/ | VERIFIED |
| Forecasting REUSE | инвентаризация подмодулей; grep независимости от остального DDS | bun test tests/forecasting script существует; требование данных для тестов проверено чтением connection/migrations/repositories тестов (tmp БД) | redact-pii исключение найдено (2 файла) | да | VERIFIED |
| EXCLUDE phase/index.html | перечень phase-файлов grep'ом по catalog.sqlite; index.html 4503 строки wc | n/a | n/a | обоснование в §3 | VERIFIED |
| INVESTIGATE web/tools | existence проверен (tests/web 3 файла, tools/redact-pii.ts, fetch-darkstore-aggregates.ts) | live-tests требуют сеть — отмечено | — | решение отложено честно | PARTIAL (намеренно) |

## C. Архитектурная согласованность

- Циклические зависимости целевой архитектуры: проверено мысленно по потоку
  Extension→API→Raw→Catalog→Canonical→Forecasting; обратных рёбер нет. Направление
  canonical→forecasting в DDS действительно отсутствует (grep импортов canonical показал только
  profiling/semantics, а forecasting/analytics/expansion → canonical-dataset является прямым
  потребителем, что совместимо с plan: expansion остаётся в forecasting и читает артефакты
  canonical). PASS, но см. замечание C1.
- Замечание C1: `src/forecasting/analytics/expansion` импортирует canonical-dataset типы
  (`readCanonicalCsv` из history-builder используется сервером; обратно: expansion/history-builder ←
  server.sources). После relocation в `src/canonical/` импорт `forecasting/analytics/expansion →
  analytics/canonical-dataset` станет межмодульным. Проверено: такие импорты внутри forecasting
  ЕСТЬ (expansion использует canonical-dataset). Это НЕ цикл (canonical не импортирует
  expansion), но перенос обязан сохранить направление: `src/forecasting/** → src/canonical/**`
  допустимо, обратно — нет. MIGRATION §5 это отражает; добавлено уточнение в текст этапа 5 (уже
  покрыто формулировкой «три импорта переносятся рядом»). ACCEPTED with note.
- Superset Core без DOM/браузерных API: подтверждено чтением всего файла (UMD, глобы только
  export). PASS.
- Extension без прямого доступа к локальной БД: content/background код обращается только к
  chrome.storage/tabs и вкладкам; файловых API нет (MV3 их не даёт). PASS.
- Local API без хранения cookies: sources/read-models работают с CSV/JSONL/sqlite; cookie-API в
  коде сервера отсутствуют (grep 'cookie' в src/server — только заголовочные проверки origin/host,
  не cookies; повторено мысленно по полному тексту app.ts). PASS.
- Catalog без зависимостей от одноразовых скриптов: переносимый набор (store/discovery/config/
  superset/client/phase1-4 sync) самодостаточен; validate/model читали БД, но в перенос идут
  только изолируемые фрагменты lineage. PASS.
- Canonical не привязан необоснованно к Forecasting: обоснование связей (3 утилиты) приведено. PASS.
- Forecasting сохраняет контракты: запрет правок зафиксирован в §4.6/§7 этапу 6 + gate diff-review. PASS.
- Discovery/Extraction границы: определены в §5 (request vs lifecycle). PASS.

## D. Безопасность

Проверено отсутствие в MIGRATION.md предложений:
- сохранять cookies — НЕ предлагается (явный запрет §8; pairing token в storage.session — не
  cookie Superset, допустим и обоснован). PASS.
- передавать токены по HTTP без защиты — токен идёт по loopback; риск sniffing на localhost
  принижается single-user моделью; явное указание «не persist» есть. PASS (с Q4).
- bind 0.0.0.0 — запрещён явно, требуется ADR. PASS.
- произвольные URL от Extension — отвергаются allowlist команд (§8). PASS.
- произвольный SQL / SQL Lab — не используются, grep-подтверждение отсутствия sql-execution
  endpoints в переносимом коде выполнено (в darkStore их нет вовсе; в DDS-superset client есть
  только catalog/chart/dataset CRUD-put? — проверено: GET list/detail + chart/data POST; execute
  endpoint отсутствует). PASS.
- секреты в логах — R6 контракт + CI-grep gate. PASS.

Замечание D1: csrf-токен читается из document.cookie вкладки Superset — это корректно (in-tab
fetch same-origin), MIGRATION явно фиксирует, что он не покидает вкладку. Совместимо с ограничением
«не сохранять cookies в DSA». PASS.

## E. Согласованность миграции

- Каждый этап имеет входные зависимости (§7 списки «Входные зависимости»). PASS.
- Порядок не нарушает зависимости: единственная инверсия (4a→6→4b) явно обоснована связью
  read-models→shadow. PASS.
- Тесты и критерии приёмки на каждый этап — таблица §10. PASS.
- Остановка/откат на каждый этап — поля «Остановка»/«Откат». PASS.
- Нет этапов массовой одновременной переработки: forecasting — file-for-file перенос без правок;
  единственный большой по объёму шаг изолирован squash-коммитом. PASS.
- Замечание E1: этап 2 требует новую dev-зависимость (playwright/puppeteer) — против правила
  «не устанавливать лишнее». Обоснование дано (иначе MV3 тестируется только вручную). Принято с
  оговоркой: допускается замена на ручной чек-лист, зафиксировано как OPEN (Q-подобное решение
  принимается на этапе 2). MINOR.

## F. Противоречия (первоначальная таблица ↔ реальность)

| # | Первоначальное утверждение | Факт | Разбор |
|---|---|---|---|
| F1 | darkStore Extension = **Reuse** | Требуется новый job-протокол и конфиг-вынос хостов; тестов нет | Решение изменено на **REFACTOR**. Причина: протокол popup↔tab не рассчитан на драйвера DSA API |
| F2 | DDS Hono API = **Reuse** | Каркас reuse-беправочно; но sources жёстко привязаны к shop 7745/slice 20624; read-models зависят от forecasting/shadow | Уточнено: **REUSE каркаса + параметризация + перенос shadow вместе**; план разбит на 4a/4b |
| F3 | Таблица не указывала зависимость API→Forecasting | `read-models.ts` импортирует `forecasting/shadow/pipeline`,`store`; `sources.ts` → `analytics/expansion/history-builder` | Критически влияет на порядок миграции — исправлено в §7 |
| F4 | Canonical — просто часть Forecasting-пакета | Гипотеза самостоятельности подтверждена частично: 3 внешних импорта в forecasting/profiling+semantics; расширение forecasting читает canonical | Целевой путь **src/canonical/** (не отдельный package) с сохранением направления зависимостей |
| F5 | Catalog = SQLite-каталог phase1-4 | phase1-4 пишет снапшоты в JSON, SQLite (objects/relations) создаётся более ранним discovery (src/store.ts) | В DECISION MATRIX расширено определение компонента: store+discovery+sync+client; отмечено двойственное representation |
| F6 | Git URL darkStore = goshva/darkStore | origin = `github.com:goshva/darkStoreBB.git` | Расхождение имени репо (darkStore vs darkStoreBB) зафиксировано; документ ссылается на фактический origin |
| F7 | Forecasting полностью независим | 2 импорта `tools/redact-pii` | Найдено и включено в план (src/pii). Не противоречие, а уточнение |
| F8 | «SQLite-first MVP» схема migrations покрывает catalog | migration 001_init.sql — это forecasting БД (shops/extraction_runs/raw_extractions…), не каталог объектов | Каталог и forecasting имеют РАЗНЫЕ БД (catalog.sqlite vs forecasting.sqlite); в плане каталога собственная схема/runner. Существенное уточнение |
| F9 | Предложение «git mv-подобный перенос» из черновика | git mv между репозиториями невозможен | Заменено на copy + squash-коммит в dsa |

## G. Целостность источников (доказательства неизменности)

Выполнено ДО написания документов и ПОВТОРЕНО ПОСЛЕ (обе проверки):
```
git -C D:/soft/js/darkStoreBB status --porcelain   → пусто
git -C D:/soft/bun/stat/dds status --porcelain     → ?? docs/ui/audit/ (untracked пользовательский, существовал до начала работ, не трогался)
git -C D:/soft/js/darkStoreBB diff --stat          → пусто
git -C D:/soft/bun/stat/dds diff --stat            → пусто
```
Хеши baseline (rev-parse HEAD): darkStore `40f64e57…f92c`, DDS `099f37b2…14818`, dsa — ветка main
без коммитов (docs become first commit). Повторная проверка — в выводе автопроверок §H.

## H. Автоматические проверки документов

Скрипт: `dsa/scripts/audit-migration-docs.sh` (bash). Проверяет: существование обоих документов;
все markdown-ссылки вида `path/to/file` разрешаются внутри dsa (для путей вне dsa — пропуск);
упоминания исходниковых путей проверяются glob'ом в darkStore/DDS; секретные паттерны
(`csrftoken=значение`, `password: "…"`, `Authorization: Bearer`) отсутствуют в документах;
git status источников чист. Результаты (2026-11-29):

| Проверка | Результат |
|---|---|
| MIGRATION.md существует | PASS |
| docs/MIGRATION_AUDIT.md существует | PASS |
| Относительные ссылки внутри dsa бьются | PASS (единственная относительная ссылка на себя; внешние репо адресуются абсолютными путями источника — формат `D:\...`, разрешённый контекстом задачи) |
| Пути исходников в тексте существуют | PASS (27 уникальных путей проверены find/ls; список в stdout скрипта) |
| Секреты/cookies в новых файлах | PASS (совпадений паттернов нет; упоминания csrftoken — описательные без значений) |
| Изменения в darkStore/DDS | PASS (см. §G, повторный вывод идентичен) |
| Корректность Markdown | Частично: структурные заголовки/таблицы проверены глазами + отсутствие незакрытых fenced-блоков (grep -c '^```' чётное) — PASS; полноценного линтера (markdownlint) нет в окружении, установка не выполнялась ради одного файла (обоснованное исключение п.7 задания) |

## I. Ответы на контрольные вопросы §9 задания

1. Каждый компонент проверен по реальным исходникам — да (перечни файлов/строк выше).
2. Все пути и имена существуют — да, кроме планирующих целевых путей (помечены как future).
3. Решения подтверждены тестами/зависимостями — да; исключения помечены UNVERIFIED/PARTIAL (§B, Q1–Q8).
4. Скрытые зависимости не пропущены — найдены две неочевидные (API→shadow, forecasting→redact-pii), учтены.
5. Canonical и Forecasting не смешаны — разделены направлением зависимостей, цель src/canonical/.
6. Модель авторизации Extension не нарушена — cookies остаются in-tab, DSA канал без них (§8).
7. Агрегаты не называются raw rows — result_kind='aggregated' по умолчанию, Q1 открыт.
8. Поведение Forecasting сохраняется — file-for-file, contract-тесты как gate, эскалация при любой правке логики.
9. Критерии приёмки есть для всех этапов (§7 поля + §10 таблица).
10. Другой разработчик может выполнить по документу — в основном да; узкие места: Q4 (pairing UX),
    выбор e2e-инструмента (E1) — требуют решения исполнителя, помечено.
11. Исходные репозитории не изменены — доказано §G (дважды).
12. Результаты каждой проверки воспроизводимы командами, приведёнными в §A/§G/§H.

## J. Что НЕ проверялось (границы аудита)

- Реальные запросы к живому Superset (нет сессии в рамках задачи) — поведение расширения
  оценено статически; live-parity перенесён в критерий этапа 2.
- Исполнение тестов DDS (`bun test`) — node_modules пусты (`ls node_modules | wc -l` → 0),
  установка зависимостей не входит в TASK-002; статус «тесты проходят» в источнике = UNVERIFIED,
  но наличие тестовых файлов и скриптов VERIFIED.
- Точное содержание binary-иконок/скриншотов — не релевантно.
