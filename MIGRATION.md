# MIGRATION.md — план переноса компонентов в DSA

**Статус: DRAFT — технически проверен, ожидает утверждения владельцем проекта.**
Проверка выполнена в рамках TASK-002; обоснования решений — в [docs/MIGRATION_AUDIT.md](docs/MIGRATION_AUDIT.md),
автоматическая самопроверка документа — в [scripts/audit-migration-docs.sh](scripts/audit-migration-docs.sh).
Дата аудита исходников: 2026-11-29. Перенос кода в рамках этого документа **не выполняется**.

---

## 1. Executive Summary

**DSA** (DarkStore Analytics) — локальная однопользовательская система исследования структуры
данных Superset: оператор через браузерную сессию находит Dashboard/Chart/Dataset, выбирает
объекты, DSA формирует Discovery Request, создаёт Extraction Job, расширение выполняет
разрешённые запросы к Chart Data API, DSA сохраняет ответы и метаданные, Catalog строит связи
и версии, Canonical Dataset готовит согласованный набор, Forecasting использует его как вход.

**Роль darkStore** (`D:\soft\js\darkStoreBB`, github.com/goshva/darkStore): источник
единственного рабочего канала авторизованного доступа к внутреннему Superset — Chrome
Extension MV3, выполняющий fetch внутри вкладки `superset.svc.vkusvill.ru` с браузерной
сессией, и компактная бизнес-логика `superset-core.js` (построение query body, агрегация
ответа, snapshot, маппинг в модель расчёта).

**Роль DDS** (`D:\soft\bun\stat\dds`, github.com/goshva/dds): источник зрелого
Bun/TypeScript-ядра — SQLite-каталог объектов Superset, read-only Hono API поверх
канонических данных, модуль Canonical Dataset и Forecasting-контур (~17 тыс. строк с
контрактами, тестами и evidence-отчётами).

**Принципы повторного использования:**
1. Всё, что имеет тесты и контракты (Forecasting, Canonical, Hono API), переносится как есть
   (REUSE) без изменения алгоритмов, формул, порогов и контрактов.
2. Рабочий, но неконфигурируемый код (superset-core, Extension, Catalog) адаптируется с
   сохранением поведения (REFACTOR).
3. Одноразовые исследовательские phase-скрипты DDS в production-контур DSA не переносятся
   (EXCLUDE).
4. Единый источник правды для бизнес-логики Superset: TypeScript-пакет `packages/superset-core`
   вместо двух JS-копий.

**Главные архитектурные решения:**
- Browser Extension остаётся **единственным** носителем браузерной сессии. DSA Local API не
  получает cookies, пароли и токены; обмен идёт только JSON-снапшотами/результатами через
  localhost HTTP с pairing token.
- Forecasting сохраняется бинарно-совместимым по поведению: перенос = смена расположения,
  приёмка = идентичность результатов тестов и эталонных отчётов.
- Canonical Dataset становится самостоятельным модулем `src/canonical/` (см. §4.5) — он зависит
  от Forecasting (profiling, semantics), но не наоборот.

---

## 2. Source Repository Baseline

Метод фиксации: `git -C <repo> rev-parse`, `git status --porcelain`, `find | grep -v node_modules | wc -l`
(2026-11-29).

> **О выборе клона-источника (уточнение TASK-002.2).** Ниже зафиксированы конкретные клоны
> и коммиты; они являются базой сравнения для всех проверок этого документа. На машине
> аудита существуют два клона DDS (`D:\soft\bun\stat\dds` — база ниже и `D:\soft\bun\dds`,
> опережающий её на 13 коммитов UI-правок, не затрагивающих `src/forecasting` и
> `src/server/sources.ts`) и клон darkStore вне каталога `D:\soft\bun`.
> Скрипт `scripts/audit-migration-docs.sh` поэтому не угадывает каталог, а сверяет HEAD
> найденного репозитория с SHA, зафиксированным в этом документе, и предупреждает при
> расхождении: проверка «чистоты» произвольного клона не доказывает неизменность базы.

### 2.1. darkStore

| Параметр | Значение |
|---|---|
| Путь | `D:\soft\js\darkStoreBB` |
| Git URL origin | `git@github.com:goshva/darkStoreBB.git` (задача указывает `github.com/goshva/darkStore` — расхождение зафиксировано в аудите, проверка F) |
| Ветка | `main` |
| Commit | `40f64e57effa1e26ae879f66b9c571ef91c0f92c` ("try fix") |
| Working tree | чистый (`git status --porcelain` пуст, `git diff --stat` пуст) |
| Файлов (без `.git`) | 47 (метод: `find . -type f \| grep -v ".git/" \| wc -l`) |
| Технологии | vanilla JS (ES5-style UMD), HTML single-file app (`index.html`, 4503 строки), Chrome Manifest V3; **package.json отсутствует**, сборщика нет |
| Тесты | юнит-тестов нет; проверочные скрипты: `ds_audit.cjs`, `ds_selfcheck.cjs`, `ds_chartcheck.cjs`, `ds_domcheck.cjs`, `ds_mobilecheck.cjs`, `ds_snapshot.cjs`, `_demo11.cjs`; артефакты в `mobile-shots/`, `docs/redesign-reference/check-reference.cjs` |

Ключевые файлы:
- `chrome-extension/`: `manifest.json`, `background.js` (185 ст.), `bridge.js` (399),
  `history.js` (122), `inject.js` (70), `popup.js` (180), `popup.html`, `superset-core.js` (167), `icons/`.
- Корень: `superset-core.js` и `history.js` — **побайтово идентичны** копиям из
  `chrome-extension/` (проверено `diff`, вывод IDENTICAL); `ds_bridge.js` (88) — Node-вариант моста;
  `SUPERSET_BRIDGE.md`, `PLAN_STRATEGY2.md`, `TODO.md`.

### 2.2. DDS

| Параметр | Значение |
|---|---|
| Путь | `D:\soft\bun\stat\dds` |
| Git URL origin | `git@github.com:goshva/dds.git` |
| Ветка | `main` |
| Commit | `099f37b2588c2c1cb821faabf81d507f14f14818` |
| Working tree | изменённых отслеживаемых файлов нет; **untracked**: `docs/ui/audit/` (5 md-файлов пользовательского аудита UI — не трогать) |
| TS-файлов в `src/` | 214 (метод: `find src -type f -name "*.ts" \| wc -l`) |
| Строк TS в `src/forecasting` | 16 875 (метод: `find src/forecasting -name "*.ts" \| xargs wc -l \| tail -1`), 94 файла (метод: `find src/forecasting -name "*.ts" \| wc -l`; сверено с `git ls-files`) |
| Тестовых файлов | 26 в `tests/` (метод: `find tests -name "*.test.ts" \| wc -l`) + 3 во `src/phase1-4/tests`, `src/phase1-5/tests`, `src/phase1-6/tests` |
| Технологии | Bun + TypeScript (ESM), `hono ^4.13.21` (единственная runtime-зависимость), `vite ^8.3.8` (dev), `bun:sqlite` нативно |
| Lock-файлы | `bun.lock` И `package-lock.json` одновременно (двойственный менеджер — риск R10) |
| Данные | **`data/` в репозитории отсутствует** (sqlite и processed данные в .gitignore); `reports/` закоммичены (JSON/MD evidence по стадиям) |

package.json scripts (подтверждено чтением): `audit`, `summary`, `search`, `object`,
`phase1-4:*` (9 шт.), `extractor:*` (4), `aggregates:*` (2+live), `dataset:access`, `pii:*` (3),
`forecast:db|profile|canonical|history|backtest|refresh|semantics|calendar|calendar-backtest|error-diagnostics|error-validation|diagnostics`,
`forecast:test` (`bun test tests/forecasting`), `api:start`, `ui:dev|build|test`.

---

## 3. Migration Decision Matrix

Итоговые решения после проверки исходников (отличия от предварительной таблицы — в §Проверка F аудита):

| Репозиторий | Компонент | Решение | Основание | Зависимости | Риски | Целевой путь |
|---|---|---|---|---|---|---|
| darkStore | Browser Extension (`chrome-extension/*`, ~1123 строк JS) | **REFACTOR** (было REUSE) | Поведение (routing сообщений, file:// fallback, CSRF-in-page) проверено руками и скриптами, НО: захардкожены host-allowlist (`goshva.github.io/darkStore`, конкретный домен Superset), прямые вызовы `SupersetCore.buildQueryBody` из inject.js, жёсткая привязка к одной вкладке, нет ни одного теста, нет манифеста конфигурации. Для модели «DSA Local API ↔ Extension» нужен новый класс сообщений (pull-by-request, job protocol) | `superset-core.js` (копия внутри extension), браузерные API (tabs/scripting/storage), домен Superset | R2 (истечение сессии), R4 (агрегаты ≠ raw), R9 (потеря связи) | `dsa/apps/extension/` |
| darkStore | Superset Core (`superset-core.js`, 167 строк) | **REFACTOR** | Чистые функции без DOM (UMD, работает в Node и браузере) — переносятся почти 1:1, но: дублирование (корень === chrome-extension/, проверено diff), константы инсталляции `BASE`, dashboard 977, datasource 3035, slice 20403 внутри модуля, `mapToForm` содержит бизнес-допущения модели darkStoreBB (perZoneCap=400, clamp 50..400), формат ES5 без типов | только стандартный JS; потребители: inject.js, bridge.js, ds_snapshot.cjs, index.html | R6 (изменение Chart Data API payload) | `dsa/packages/superset-core/` (TS) |
| DDS | SQLite Catalog (discovery/catalog: `src/store.ts`, `src/discovery.ts`, `src/cli.ts`, `src/config.ts`, `src/superset.ts`, `src/phase1-4/`) | **REFACTOR** | Схема минимальна и пригодна как основа, но разбросана: `CatalogStore` (objects/relations, 2 таблицы) vs 27 phase-скриптов, читающих `catalog.sqlite` напрямую; phase1-4 пишет снапшоты в JSON, а validate читает SQLite — два параллельных representations; checkpoint/resume реализован в catalog-sync корректно и заслуживает сохранения | `src/superset.ts` (client, 401 стр.), `src/config.ts` (env), bun:sqlite | R11 (права пользователя), R6 | `dsa/src/catalog/` |
| DDS | Hono API (`src/server/*`, 6 файлов) | **REUSE каркаса + EXTENSION** (уточнение к REUSE) | Security-каркас (Host/Origin allowlist, loopback bind, error contract с eventId, блокировка mutating methods) качественный и покрыт `tests/server/api.test.ts, hardening.test.ts, ui-3.test.ts` — переносится без изменений логики. Но endpoints завязаны на фиксированные пути `data/processed/.../7745/...` и `SHOP_NO="7745"` (sources.ts), то есть на один магазин/метрику; для DSA это стартовая точка, новые endpoints (Discovery/Extraction/Jobs) добавляются отдельным заданием | `src/forecasting/shadow/*` (read-models импортируют pipeline/store!), `src/web/api/client.ts` (тесты) | R10 | `dsa/src/api/` |
| DDS | Canonical Dataset (`src/forecasting/analytics/canonical-dataset/`, 1629 строк, 9 файлов) | **REUSE кода + RELOCATE** (подтверждена гипотеза выделения) | Модуль декомпозирован (builder/selection/validation/reconciliation/decision/types/reports), полностью покрыт `tests/forecasting/canonical-dataset.test.ts`; ядро builder НЕ трогает БД (получает массивы строк). Гипотеза «самостоятельный модуль» ПОДТВЕРЖДЕНА частично: внешние импорты — **4 модуля**: `../profiling/read-only`, `../profiling/metrics-profile`, `../profiling/report`, `../semantics/metric-registry`; переносятся вместе с ним или инкапсулируются (перепроверено в TASK-002.2, см. §4.5.2) | profiling (read-only, metrics-profile, report), semantics (metric-registry), bun:sqlite (тип, в source-loader), CLI: `cli/canonical.ts` (пути `--db data/forecast/forecasting.sqlite`) | R12 (пути к данным), R5 | `dsa/src/canonical/` |
| DDS | Forecasting (`src/forecasting/*` 94 файла + `tests/forecasting/*` 20+ файлов) | **REUSE без изменения бизнес-логики** | Контракты зафиксированы документацией (`docs/forecasting/contracts/*.md`), тестами (`bun test tests/forecasting`) и evidence-отчётами `reports/forecasting/stage-3.*` (закоммичены — есть база эквивалентности). Внешних зависимостей от остального DDS **нет**: проверено grep — импортов `../config`, `../superset`, `../phase*`, `../../src` из `src/forecasting` не найдено (внутренние связи между подмодулями forecasting, например `analytics/expansion → ingestion/artifact-reader`, перечислены в §6). Исключение: `redactText` из `tools/redact-pii.ts` (2 файла: ingestion/importer.ts, reconciliation/normalizer.ts) | `tools/redact-pii.ts` → перенести в `dsa/src/pii/`; env/пути через config; `bun:sqlite`, `node:fs` | R12, R13 (воспроизводимость) | `dsa/src/forecasting/` |
| darkStore | Остальное (`index.html`, `present.html`, mobile-shots, docs/redesign-reference, PLAN_STRATEGY2.md, TODO.md) | **EXCLUDE** | Одностраничный калькулятор-прототип с собственным localStorage-состоянием; его бизнес-функции в DSA не заявлены; скриншоты/презентации — архив исходного проекта | — | потеря справочника по бизнес-логике расчёта (компенсируется ссылкой на commit) | не переносится (остаётся в истории darkStore) |
| DDS | Phase-скрипты (`src/phase1-*`, корневые `src/phase1-1-*.ts` … `src/phase1-audit.ts`, `src/check-darkstore-7745.ts`, `src/decode-csv.ts`) | **EXCLUDE** (кроме извлекаемых фрагментов в Catalog) | Прямое требование задания: одноразовые исследовательские скрипты не переносятся; их выводы сохранены в `reports/` и `docs/phase-01-5/` (переносится только как reference-документация по решению) | config, superset client | утрата воспроизведения отдельных проверок (компенсируется git-history DDS) | не переносится |
| DDS | Web UI (`src/web`, vite) | **INVESTIGATE** | Есть `ui:dev/build/test`, тесты `tests/web/*` (3 файла); потребность Workbench в DSA не подтверждена кодом — решение принимается после Discovery-UX макета | server api client | — | пока `dsa/docs/reference/dds-web/` (только если понадобится) |
| DDS | `tools/superset-extractor`, `tools/fetch-darkstore-aggregates*` | **INVESTIGATE** | Содержат live-тесты против реального Superset (`SUPERSET_LIVE_TESTS=1`) и живой HAR-audit; могут дать эталоны payloads для тестов superset-core в DSA, но зависят от сети/сессии | reports/har-sync-audit | R2 | решение на этапе 3 |

Проверки фактов, стоящих за таблицей: `diff superset-core.js chrome-extension/superset-core.js` → IDENTICAL;
grep импортов forecasting → внешних связей нет (кроме tools/redact-pii); список CREATE TABLE каталога
прочитан из `src/store.ts`; ID 977/3035/20403 прочитаны из `superset-core.js`; SLICE_ID=20624 и SHOP_NO="7745"
прочитаны из `src/server/sources.ts`.

---

## 4. Детали аудита по компонентам

### 4.1. darkStore — Browser Extension (REFACTOR)

Найдено и проверено:
- **Manifest V3** (`chrome-extension/manifest.json`): permissions `tabs, scripting, storage`;
  host_permissions: `superset.svc.vkusvill.ru/*`, `goshva.github.io/darkStore/*`, `file:///*`,
  `http://localhost/*`, `http://127.0.0.1/*`. Два блока content_scripts: на Superset (core+inject),
  на darkStoreBB-страницы (core+history+bridge).
- **Message routing** (`background.js`): типы `DARKSTORE_PULL`, `DARKSTORE_PULL_ALL`,
  `DARKSTORE_TABS`, `DARKSTORE_APPLY_TO_PAGE`, `DARKSTORE_FACTS`, прогресс `DARKSTORE_PROGRESS`.
  Service worker сам НЕ ходит в сеть — все fetch идут внутри вкладки Superset через
  `chrome.scripting.executeScript` + `chrome.tabs.sendMessage`.
- **Cookies/авторизация** (`inject.js`): fetch с `credentials:'same-origin'`; csrf читается из
  документа (`document.cookie` csrftoken) и передаётся заголовком `x-csrftoken` **только в
  пределах вкладки Superset**. Подтверждено чтением всего файла: cookies/заголовки НИКУДА
  наружу (ни в DSA, ни в darkStoreBB-вкладку) не пересылаются — в ответе едет только
  {snapshot, mapped, range}.
- **Обработка ошибок авторизации**: 401/403 → сообщение «не авторизованы»; redirect на /login →
  «сессия истекла»; не-JSON → предупреждение. Есть, но текстовое, без machine-readable кодов.
- **file://**: двойной fallback в background (query по glob + ручной матчинг URL +
  `isAllowedFileSchemeAccess` с подсказкой пользователю). Реализовано аккуратно.
- **Зависимость от конкретной инсталляции**: домен Superset, GitHub Pages URL тёмного склада,
  номер магазина в URL-параметрах (`?shopno=`) — всё захардкожено в трёх местах
  (manifest, background, inject/popup).
- **Тесты**: отсутствуют полностью (unit/e2e). Проверочные cjs-скрипты тестируют страницу,
  не расширение.
- **Риск при работе через локальный API DSA**: текущий протокол «popup → service worker →
  вкладка» не рассчитан на внешнего драйвера (DSA API). Нужны: новая пара сообщений
  (job request/status), origin/token validation для локального канала, ограничение набора
  разрешённых запросов allowlist'ом endpoint'ов Superset.

Вердикт: переносится структура и весь plumbing (REUSE-частично), протокол расширяется
(REFACTOR), константы выносятся в config. Целевой путь `dsa/apps/extension/`.

### 4.2. darkStore — Superset Core (REFACTOR)

Функции и их свойства (прочитан весь файл, 167 строк):
- `buildQueryBody(filters)` — чистая (кроме `todayISO()` при отсутствии filters.time_range);
  использует DATASOURCE_ID 3035, SLICE_ID 20403, DASHBOARD_ID 977, BASE, METRICS[6], фильтр
  `feature_tt IN ['ДаркСтор']` — всё константы инсталляции.
- `chartUrl()` — чистая, те же константы.
- `aggregateRows(chartJson)` — чистая функция парсинга ответа Chart Data API; бросает Error при
  пустом ответе; взвешенная доля `share_not_in_slot` по qty_orders_delivered.
- `toSnapshot(acc, meta)` — чистая; поля: orders_per_day, decline_rate_pct, avg_check_rub,
  revenue_rub, share_not_in_slot_pct, by_service[].
- `mapToForm(snap)` — чистая, но специфична для формы darkStoreBB (patch: ordersPerZoneDay,
  zonesCount, cost, lateness; perZoneCap=400, clamp 50..400) —candidates for split: generic vs
  model-specific.
- Хелперы дат (mondayOf/weekDates/lastDaysRange/iso…) — чистые, ISO/локальные даты, неделя Пн–Вс.
- Побочных эффектов (сеть, DOM, хранилища) в модуле нет. Дублирование: 2 побайтовые копии.
- Потребители: inject.js (buildQueryBody/chartUrl/aggregateRows/toSnapshot/mapToForm/yesterdayISO/lastDaysRange),
  bridge.js (mapToForm), history.js (mondayOf), ds_snapshot.cjs (Node), index.html.

Целевой пакет:
```
packages/superset-core/
  src/
    index.ts          # публичный API
    types.ts          # ChartDataResponse, Snapshot, QueryFilters, CoreConfig
    query.ts          # buildQueryBody(config, filters), chartUrl(config)
    aggregate.ts      # aggregateRows, toSnapshot
    dates.ts          # iso, mondayOf, weekDates, lastDaysRange
    config.ts         # { baseUrl, dashboardId, datasourceId, sliceId, serviceFilter, metrics }
  test/               # перевод проверок ds_snapshot.cjs + новые unit-тесты на fixture-ответах
```
Сборка: ESM-экспорт для Bun/Node (import "packages/superset-core") и отдельный IIFE-бандл
(esbuild, доступный в репо как devDependency DDS-adjacent инструментов — в dsa добавляется на
этапе 1) для content-script расширения. Один исходник — два артефакта. Две независимые копии
бизнес-логики не допускаются; JS-копии в darkStore помечаются замороженными.

ID 977/3035/20403 и домен — только в конфиге экземпляра (`configs/vkusvill-prod.json`), не в коде.

### 4.3. DDS — SQLite Catalog (REFACTOR)

Фактическое состояние:
- Схема каталога: `src/store.ts` — 2 таблицы `objects(object_type, object_id, title,
  payload_json, collected_at)` PK(object_type,object_id) и `relations(parent_type,parent_id,
  child_type,child_id,relation_type)` PK(все 5). WAL. Никаких миграций каталога нет — схема
  создаётся `CREATE TABLE IF NOT EXISTS` в конструкторе.
- `data/catalog.sqlite` игнорируется git'ом (.gitignore `*.sqlite`); физически отсутствует в
  working tree — тесты, требующие БД, пропускают проверки (`if (!existsSync(DB)) return;`).
- Читатели/писатели: писатель — discovery (`src/discovery.ts` через CatalogStore); читатели —
  27 файлов phase1-*/корневых скриптов (перечислены grep'ом). Phase1-4 каталог Superset синхронизирует
  в JSON-снапшоты `data/snapshots/phase-01-4/` с checkpoint/resume (`.checkpoint/<resource>/page-N.json + state.json`)
  и явно НЕ трогает catalog.sqlite.
- Линейка идентификаторов в существующих данных: `object_id` = числовой ID Superset (source_id);
  производные mapping-файлы: `docs/phase-01-5/16_external_id_mapping.csv`,
  `15_source_of_truth_matrix.csv`. Отдельных «discovery_id»/«dss_id» колодок в схеме НЕТ
  (UNVERIFIED: существование dss_id вне упоминаний сервиса "dss-api"; проверено grep — термин
  `dss` встречается только как имя сервиса API).
- Транзакции: в store.ts UPSERT построчно, без явных BEGIN/COMMIT batch; в forecasting-store —
  отдельные репозитории (см. 4.6).
- Тест `src/phase1-4/tests/sqlite-readonly.test.ts`: quick_check readonly-соединения, сравнение
  counts с backup, попытка записи должна падать, статическая проверка что phase1-4 открывает
  SQLite только readonly. Все четыре условия работают only-if-БД-есть.

Целевая структура DSA:
```
src/catalog/
  schema.sql           # objects, relations (+versions, см. ниже) + миграционный runner
  store.ts             # CatalogStore из DDS (поведение сохраняется)
  sync.ts              # catalog-sync из phase1-4: page-size, checkpoint/resume, partial errors
  lineage.ts           # извлечение связей dashboard→chart→dataset (фрагменты phase1-4/model.ts)
  ids.ts               # правила отображения source_id <-> internal id
```
Идентификаторы (решение по разделению):
- `source_id` — внешний ID объекта в Superset (chart/dataset/dashboard id). Существующий
  `objects.object_id` импортируется как `source_id` без переопределения смысла.
- `discovery_id` — внутренний первичный ключ обнаруженного объекта (uuid), вводится потому что
  объект может быть переобнаружен несколько раз (коллизии по collected_at в текущей схеме).
  Маппинг: `(source_kind, source_id) → discovery_id`, уникальный индекс.
- `dss_id` — **НЕ вводится**: фактического бизнеса-носителя dss_id в коде DDS не найдено
  (см. UNVERIFIED выше). Если совместимость с DSS потребуется, решается на этапе интеграции
  через отдельное задание.

Phase-зависимости (блокирующие независимый перенос, фиксируются отдельно):
`src/phase1-4/utils.ts` (SNAPSHOT_ROOT, atomic writes), `src/superset.ts` (клиент, пагинация),
`src/config.ts` (env SUPERSET_*). Клиент и конфиг переносятся в `src/superset-client/` и
`src/config.ts` DSA; utils — инлайн в sync.ts.

### 4.4. DDS — Hono API (REUSE каркаса + EXTENSION)

Проверено:
- `src/server/index.ts` (13 стр.): Bun.serve, bind строго `127.0.0.1`, порт `DSS_API_PORT ?? 8787`,
  самопроверка факта bind и выход при неожиданном hostname.
- `src/server/app.ts`: ALLOWED_HOSTS {127.0.0.1, localhost, ::1}, ALLOWED_ORIGINS
  {http://127.0.0.1:5173, http://localhost:5173}; разбор Origin через URL, «null» и мусор
  отсекаются; same-origin по Host; security-заголовки no-store/nosniff/no-referrer; onError →
  код+eventId без leak стека/путей (R6).
- `src/server/routes.ts`: GET `/api/health`, `/api/v1/overview|history|history/coverage|shadow/forecasts|shadow/reconciliations|shadow/monitor`;
  все POST/PUT/PATCH/DELETE на `/api/*` → 405 METHOD_NOT_ALLOWED.
- `src/server/api.ts`: контракт `ok/notAvailable/fail`, статусы `ok | not_available | error`,
  meta{generatedAt, source, readOnly:true, checksum…}.
- `src/server/sources.ts`: PROJECT_ROOT от import.meta.dir (не cwd); пути канонического CSV и
  shadow JSONL зафиксированы под shop 7745; CANONICAL_COLUMNS — точный порядок 8 колонок;
  sha256-чексумы файла и нормализованных точек.
- `src/server/services/read-models.ts`: лимиты (max 1000), валидация дат (реальный календарь),
  summary-агрегация только по доступным дням, флаг truncated; **импортирует
  `../../forecasting/shadow/pipeline` и `../../forecasting/shadow/store`** — API связан с
  Forecasting сильнее, чем выглядело в первоначальной таблице.
- Тесты `tests/server/`: api.test.ts, hardening.test.ts, ui-3.test.ts (контрактные; импортуют
  `src/web/api/client` — значит минимальный набор web-клиента тоже входит в перенос).

Вердикт: каркас (app/api/routes-security/health/history/coverage/shadow) — REUSE без изменений;
жёсткие пути 7745 — параметризация (конфиг shops); новые endpoints не реализуются в TASK-002,
фиксируются требованиями:

| Endpoint (будущий) | Метод | Требование | Совместимость |
|---|---|---|---|
| `/api/v1/discovery/requests` | POST | создать Discovery Request (выбранные объекты), тело без URL произвольного хоста | тот же error contract, 405-правило снимается точечно для job-маршрутов |
| `/api/v1/extraction/jobs` | POST/GET | создание/список Extraction Job; job = (shop, date-range, allowed slice list) | статусы: pending/running/partial/completed/failed |
| `/api/v1/extraction/jobs/:id` | GET | статус + прогресс (done/total как в pullWeeks) | meta.source = catalog |
| `/api/v1/extraction/jobs/:id/retry` | POST | resume по checkpoint, идемпотентно (payload_sha256 unique уже есть в raw_extractions) | 409 если running |
| `/api/v1/objects/select` | POST | выбор оператора (discovery_id list) | write-lite, только таблица selections |
| `/api/v1/extraction/results/:jobId` | GET | отдача сохранённых ответов/снапшотов | pagination по образцу parseLimit |

Для каждого — обязательная часть: allowlist команд (endpoint → фиксированный set действий
расширения), никаких pass-through URL/SQL.

### 4.5. Canonical Dataset (REUSE + RELOCATE)

Подтверждено чтением всех 9 файлов и CLI:
- Архитектура потока: `source-loader.loadMetricRows(db, ...)` (readonly SQL по forecast sqlite)
  → `selection.selectCanonicalSource` (канدیدаты slice по метрике) → `decision.CANONICAL_DECISION`
  (жёстко зафиксированный business decision: slice 20624 / dataset / shop 7745, verifyDecision())
  → `builder.buildCanonicalDailyDataset(rows, input)` (чистая сборка; правила: один slice_id,
  строки без даты не попадают, NULL не ноль, дубликаты — issue) → `validation.validateCanonicalDataset`
  → `reconciliation.reconcileDataset` → `reports.writeStage32Artifacts` (CSV+MD+JSON артефакты).
- Входы: SQLite forecast-БД (`--db data/forecast/forecasting.sqlite` по умолчанию) или массивы
  строк; выходы: canonical CSV со схемой 8 колонок (совпадает с CANONICAL_COLUMNS сервера —
  контракт подтверждён с обеих сторон), отчёты stage-3.2.
- Доказательства корректности: `tests/forecasting/canonical-dataset.test.ts`, закоммиченные
  `reports/forecasting/stage-3.2/*.json` и `stage-3.3/*` (profile, reconciliation, leakage).
- Гипотеза «самостоятельный модуль»: **подтверждена с уточнением**. Ядро (builder/selection/
  validation/reconciliation/decision/types) не требует forecasting-БД и не импортирует forecasting-модули,
  КРОМЕ четырёх внешних зависимостей (см. таблицу ниже). Вариант `packages/canonical-dataset/` потребовал бы
  либо дублировать эти утилиты, либо тянуть package-зависимости обратно в forecasting. Решение: целевой путь
  **`dsa/src/canonical/`** (не package), четыре зависимости устраняются **точечно и предсказуемо** (см. таблицу ниже),
  логика сборки датасета не меняется. Разделение Canonical⊥Forecasting достигается направлением зависимостей:
  forecasting/canonical использует shared, но не наоборот.

#### 4.5.1. Таблица переноса файлов Canonical Dataset (файл → новый путь → этап → изменение логики)

| Исходный файл (DDS) | Целевой путь (DSA) | Этап | Изменение логики при переносе |
|---|---|---|---|
| `analytics/canonical-dataset/types.ts` | `src/canonical/types.ts` | 5 | нет (чистые типы, 0 внешних импортов) |
| `analytics/canonical-dataset/decision.ts` | `src/canonical/decision.ts` | 5 | нет (константы + `verifyDecision`, 0 внешних импортов) |
| `analytics/canonical-dataset/selection.ts` | `src/canonical/selection.ts` | 5 | нет (чистые функции над `SliceCandidateStats[]`) |
| `analytics/canonical-dataset/builder.ts` | `src/canonical/builder.ts` | 5 | нет логики; импорт `./types` → тот же относительный путь |
| `analytics/canonical-dataset/validation.ts` | `src/canonical/validation.ts` | 5 | **замена 2 импортов**: `../profiling/metrics-profile.{addDays,calendarRange}` → `src/shared/time-series` (см. 4.5.2) |
| `analytics/canonical-dataset/reconciliation.ts` | `src/canonical/reconciliation.ts` | 5 | нет логики; только `./types`, `./builder` |
| `analytics/canonical-dataset/reports.ts` | `src/canonical/reports.ts` | 5 | **замена 1 импорта**: `../profiling/report.toCsv` → `src/canonical/csv.ts` (копия pure-функции, поведение идентично RFC-4180) |
| `analytics/canonical-dataset/source-loader.ts` | `src/canonical/source-loader.ts` | 5 | **замена 1 импорта**: `../profiling/read-only.queryAll` → локальный readonly-helper `src/canonical/read-only.ts` (guard SELECT/WITH без изменения SQL) |
| `analytics/canonical-dataset/index.ts` | `src/canonical/index.ts` | 5 | нет (re-export barrel) |
| `cli/canonical.ts` | `src/canonical/cli.ts` | 5 | **пути по умолчанию** (`--db/--out/--data-out`) читаются из config/env; импорты `../analytics/*` → `./`; логика 0/1/2/3 exit-кодов сохраняется |

#### 4.5.2. Устранение четырёх внешних зависимостей (точно, без «при необходимости»)

Перепроверено в TASK-002.2 сплошным извлечением импортов из `analytics/canonical-dataset/**`
(`grep -E "from ['\"]"`): внешними для модуля являются **ровно четыре** спецификатора,
ведущие в forecasting-дерево. Прочие импорты — `node:fs/promises`, `node:path`, `bun:sqlite`
(только тип) и относительные `./*` внутри модуля.

| Зависимость (сейчас) | Откуда используется | Решение при переносе | Почему это НЕ меняет логику |
|---|---|---|---|
| `profiling/read-only.{queryAll,openReadOnlyDatabase,readIntegrity,readTableCounts}` | `source-loader.ts`, `cli/canonical.ts` | копировать как `src/canonical/read-only.ts` (единственный владелец — canonical) | чистые guard-функции над `bun:sqlite`; SQL не меняется; `PRAGMA query_only=1` сохраняется |
| `profiling/metrics-profile.{addDays,calendarRange}` | `validation.ts` | вынести в `src/shared/time-series.ts` (общий для canonical и forecasting) | детерминированные date-utils без состояния; одинаковая семантика Europe/Moscow исключена (см. 4.5.3) |
| `profiling/report.toCsv` | `reports.ts` (`canonicalCsv()`) | копировать как `src/canonical/csv.ts` (поведение RFC-4180 идентично) | чистая функция форматирования; порядок и состав 8 колонок задаются в `reports.ts` и не меняются |
| `semantics/metric-registry.{METRIC_REGISTRY,TARGET_METRIC_*,validateRegistry,assertMetricUsable}` | `cli/canonical.ts`, `reports.ts` | копировать реестр как `src/canonical/metric-registry.ts`; оставить единственный источник истины (canonical владеет реестром метрик целевого датасета) | данные-константы + валидация; значения не правятся |

После этих замен Canonical **не имеет ни одного импорта из forecasting-дерева**: все четыре связи разорваны
копированием leaf-утилит (не изменением алгоритмов). Прогон `tests/forecasting/canonical-dataset.test.ts`
на скопированных файлах подтверждает эквивалентность (экспортируемые символы те же).

**Направление разрешённых импортов после миграции (проверено по фактическому графу, TASK-002.2).**
Разрешение формулируется по видам связи, а не «по вкусу»:

| Вид связи | Разрешено | Запрещено |
|---|---|---|
| code-dependency (import) | `src/forecasting/** → src/canonical/**`; `src/forecasting/** → src/shared/**`; `src/canonical/** → src/shared/**`; `src/api/** → src/forecasting/**` (существующая связь `read-models.ts → shadow/{pipeline,store}`) | `src/canonical/** → src/forecasting/**`; `src/shared/** → src/canonical/**` или `→ src/forecasting/**` |
| data-dependency (файл-артефакт CSV) | `src/forecasting/**` читает canonical CSV через `readCanonicalCsv()`; `src/api/sources.ts` — тот же путь | запись canonical CSV из forecasting-кода |
| запрещённое ребро | — | `src/canonical/** → src/api/**`, `src/canonical/** → src/catalog/**` (canonical не знает про каталог и API) |

Ключевое уточнение: **code-import модуля `canonical-dataset` из forecasting отсутствует** — forecasting
(включая `analytics/expansion`, `analytics/adaptive-baseline` и все `cli/*`) читает только *выходной
артефакт* через `readCanonicalCsv()`. Поэтому сохранение границы требует удержать контракт CSV, а не
воспроизводить граф импортов (см. §5).
- Захардкоженные decision-константы (20624/7745) остаются в `CANONICAL_DECISION` как
  исторический baseline; для новых объектов добавляется config override (этап интеграции).

### 4.5.3. Контракт Raw→Canonical (доказательство совместимости)

**Оговорка о термине «Raw».** В DSA «raw» — это `raw_extractions` (JSON payload + `payload_sha256`
UNIQUE, см. `001_init.sql`). Canonical Dataset **не читает `raw_extractions` напрямую**: его вход —
агрегированная таблица `daily_metrics` (построена ingestion/normalizer из raw). Значит контракт
Raw→Canonical раскладывается на цепочку `raw_extractions → daily_metrics → canonical CSV`, где
первое звено отвечает за дедупликацию и provenance на уровне payload, второе — за нормализацию в
метрику, третье — за канонический выбор slice. Ниже сопоставлены фактические схемы и код.

#### 4.5.3.0. Четыре РАЗНЫХ предмета доказательства (не смешивать)

Совместимость «raw → canonical» — это не одно утверждение, а четыре независимых. Они доказаны в
разной степени, и смешение уровней ранее приводило к завышению вывода (исправлено в TASK-002.2).

| № | Предмет доказательства | Что именно проверено | Статус |
|---|---|---|---|
| E1 | **Существующий DDS Canonical Builder** (`analytics/canonical-dataset/**`) | прочитаны все 9 файлов + CLI; построен полный список импортов; 4 внешних спецификатора (см. §4.5.2); состав и порядок 8 колонок CSV сверены с `server/sources.ts:CANONICAL_COLUMNS` литерально | **VERIFIED** (модульный уровень) |
| E2 | **Существующий формат `daily_metrics`** (`001_init.sql`) | прочитана DDL: 16 колонок, natural key `UNIQUE(shop_no,date,slice_id,dimension_1,dimension_2,metric,transform_version)`, CHECK-ограничения доменов; проверено соответствие колонок входу builder | **VERIFIED** (схемный уровень) |
| E3 | **Новый DSA Extraction Engine** (получение данных из Superset) | в репозитории `dsa` **отсутствует**: нет ни кода, ни контракта, ни тестов — только требование в §7 (этап 7) | **NOT IMPLEMENTED** |
| E4 | **Будущий adapter/normalizer raw → `daily_metrics`** | кода нет. Ниже (§4.5.3.7) зафиксированы *требования* к его входу и обязательные поля provenance — это спецификация, а не доказательство | **SPEC ONLY / UNVERIFIED** |

**Следствие (обязательная формулировка статуса).** Пока E4 не предъявлен как контракт
преобразования и интеграционный тест, любое утверждение вида «Extraction Engine совместим с
Canonical» **недопустимо**. Корректная формулировка:

> **COMPATIBLE AT MODULE LEVEL / UNVERIFIED AT EXTRACTION INTEGRATION LEVEL** —
> совместимы *существующий* DDS Canonical Builder и *существующий* формат `daily_metrics`
> (E1+E2). Совместимость *будущего* Extraction Engine с Canonical (E3+E4) не проверена и
> не может считаться доказанной до появления нормализатора и интеграционного теста.

#### 4.5.3.1. Вход `daily_metrics` (SQLite, ключевые колонки и ограничения)

| Поле | Тип | NULL | Ограничение |
|---|---|---|---|
| shop_no | TEXT FK | Нет | REFERENCES shops(shop_no) |
| date | TEXT | Нет | CHECK GLOB `[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]` |
| slice_id | INTEGER | Нет | — |
| dataset_id | INTEGER | **Да** | — |
| dimension_1 | TEXT | Нет | DEFAULT '' |
| dimension_2 | TEXT | Нет | DEFAULT '' |
| metric | TEXT | Нет | — |
| metric_kind | TEXT | Нет | CHECK IN ('additive','ratio') |
| value | REAL | **Да** | — |
| evidence_status | TEXT | Нет | CHECK IN ('actual','derived','estimated','planned','assumed','unknown') |
| data_status | TEXT | Нет | CHECK IN ('full','partial','truncated','none') |
| run_id | INTEGER FK | **Да** | REFERENCES extraction_runs(run_id) |
| transform_version | TEXT | Нет | — |

`UNIQUE (shop_no, date, slice_id, dimension_1, dimension_2, metric, transform_version)` — одна строка
на дату/срез/комбинацию измерений на уровне БД. Дубликаты по дате **внутри одного slice_id** невозможны,
но могут появиться, если `dimension_1`/`dimension_2` различаются (несколько строк на одну дату).

#### 4.5.3.2. Выход `canonical CSV` (8 колонок, `reports.ts:canonicalCsv()`)

| Колонка CSV | Тип в `CanonicalDailyObservation` | NULL | Откуда |
|---|---|---|---|
| date | `string` | Нет | `row.date` |
| shop_no | `string` | Нет | `input.shopNo` (параметр CLI, = shop_no входа) |
| metric | `string` | Нет | `input.metric` (TARGET_METRIC_KEY из реестра) |
| value | `number` | Нет | `row.value` после reject-фильтров |
| source_slice_id | `number` | Нет | `row.sliceId` |
| source_dataset_id | `number \| null` | **Да** | `row.datasetId` |
| source_run_id | `string \| null` | **Да** | `row.runId === null ? null : String(row.runId)` |
| quality_status | `full \| conditional \| blocked` | Нет | `datasetQuality` (агрегат) |

#### 4.5.3.3. Правила преобразования (соблюдение бизнес-правил)

| Условие | Реакция builder | Эффект |
|---|---|---|
| `row.value === null` | issue `null_value` (error), reject (`continue`) | дата **исключается**, `rejectedRows++`, `blocked` |
| `row.value < 0` | issue `negative_value` (error); **строка НЕ отклоняется** — в `builder.ts:75-78` нет `continue` и нет `rejectedRows++` | значение **остаётся** в `observations`, датасет помечается `blocked` |
| `!Number.isInteger(row.value)` | issue `fractional_value` (warning), **include** | `conditional` |
| `row.runId === null` | issue `missing_run_id` (warning), **include** | `conditional` |
| `dateRows.length !== 1` (дубликаты на дату) | issue `multiple_rows_per_date` (error), reject всех (`continue`) | `rejectedRows += dateRows.length`, `blocked` |
| `row.date === ""` | попадает в `totalsRows`, **не** в `observations` | `excludedTotalsRows++`, issue `excluded_totals` (info) |
| date вне `[from, to)` | не попадает в `inWindow` | строка игнорируется |

Только два условия реально исключают дату из набора: `null_value` и `multiple_rows_per_date`.
Отрицательное значение проходит в набор — это существенное уточнение TASK-002.2 (ранее в таблице
утверждалось «reject», что не соответствует коду).

Агрегат `quality`: `blocked` при наличии хотя бы одного `blocked`, иначе `conditional` при `conditional`,
иначе `full`. Применяется одинаково ко всем observation-строкам (единый статус датасета).

**Правило публикации (согласовано в TASK-002.2).** `quality_status` — это *диагностическая метка
датасета*, а **не разрешение на публикацию**. Публикация canonical CSV в локальный API запрещена,
если в наборе присутствует значение, не проходящее серверный валидатор:

- при наличии `fractional_value` (нецелое значение) — **публикация запрещена**;
- при наличии `negative_value` (отрицательное значение осталось в `observations`) — **публикация запрещена**;
- `quality_status=conditional` **не является** разрешением на публикацию и не снимает этот запрет;
- `quality_status=blocked` — публикация запрещена тем более.

Причина: серверный валидатор (`server/sources.ts`) принимает только десятичные неотрицательные целые
(`DECIMAL_UNSIGNED_INTEGER = /^\d+$/`), см. §4.5.3.4. Проверка выполняется **перед** записью артефакта
в каталог, читаемый API: либо нормализация на уровне ingestion (за рамками Canonical, см. §4.6), либо
отказ от публикации с явной диагностикой. Исходный алгоритм `builder.ts` при этом **не меняется** —
меняется только условие допуска артефакта к публикации (см. также §7, этап 5 и §10).

#### 4.5.3.4. Совпадение с серверным валидатором (`server/sources.ts:CANONICAL_COLUMNS`)

Сервер ожидает **тот же** порядок 8 колонок: `date, shop_no, metric, value, source_slice_id,
source_dataset_id, source_run_id, quality_status` — подтверждено совпадением литералов в
`reports.ts:275-281` и `sources.ts:28` (имена и порядок совпадают посимвольно). Проверки сервера
разнесены по уровням: часть подтверждается статически (сверка констант и схемы), часть —
**только интеграционным тестом** на реальном выходе builder'а.

| Проверка сервера (`sources.ts`) | Поведение builder | Уровень | Статус |
|---|---|---|---|
| `header.length === 8`, имена и порядок колонок (стр. 76-80) | всегда 8 колонок (`reports.ts:canonicalCsv`) | модульный | **VERIFIED** (сверка литералов) |
| `shopNo === SHOP_NO ("7745")` | `input.shopNo` — значение CLI/config | модульный | **VERIFIED** при дефолтной конфигурации; смена магазина — только после параметризации (Q8) |
| `metric === TARGET_METRIC ("qty_orders_delivered")` | `input.metric = TARGET_METRIC_KEY` из реестра | модульный | **VERIFIED** (метрика согласована) |
| `sliceId === String(SLICE_ID) ("20624")` | `CANONICAL_DECISION.sliceId = 20624` | модульный | **VERIFIED** |
| `DECIMAL_UNSIGNED_INTEGER = /^\d+$/` (стр. 105, 161) | builder **пропускает** `fractional_value` (`conditional`) и **оставляет в наборе** `negative_value` (`blocked`) | интеграционный | **UNVERIFIED / потенциальный FAIL** |
| Формат даты `/^\d{4}-\d{2}-\d{2}$/` (стр. 121) | `date` из `daily_metrics` (TEXT) | модульный | **VERIFIED** (формат проверяется с обеих сторон) |
| Реальность календарной даты `isRealCalendarDate()` — round-trip через `Date.UTC` (стр. 31-36) | builder календарь **не** перепроверяет; источник — `daily_metrics` с `CHECK (date GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]')` | интеграционный | **GLOB ≠ календарная валидация** |
| `points.length === lines.length - 1` (строки не потеряны, стр. 118) | builder не пропускает валидные строки | интеграционный | **UNVERIFIED** (тест не предъявлен) |
| Хронология `point.date > previous` (стр. 123) | `byDate` обходится в порядке `localeCompare` | модульный | **VERIFIED** (сортировка ISO-строк эквивалентна хронологии) |

**Два разрыва, которые нельзя закрывать словом «совместимо»:**

1. **Числовой домен.** Сервер принимает только `^\d+$`. Builder же *сознательно* не отбрасывает
   дробные (`warning` → `conditional`) и **не отбрасывает отрицательные** (`error` → `blocked`, но
   строка остаётся в `observations`, см. §4.5.3.3). Значит при `value = 1.5` или `value = -3` выход
   builder'а будет **отвергнут** сервером (`DATA_SOURCE_CORRUPTED`). Аргумент «`qty_orders_delivered`
   — счётчик (`additive`, `unit='orders'`)» объясняет *происхождение* дефекта, но **не делает**
   конкретный набор совместимым: совместимость зависит от данных, а не от типа метрики. Поэтому
   §4.5.3.3 запрещает публикацию при таких значениях, а §10 требует негативного теста.
2. **Дата: формат ≠ календарь.** `CHECK ... GLOB` из `001_init.sql` проверяет **только форму
   строки**: `2026-02-30` и `2026-99-99` проходят GLOB успешно. Полноценная календарная проверка
   существует **только** на стороне сервера (`isRealCalendarDate`, round-trip). Следовательно GLOB
   в `daily_metrics` **не является** доказательством реальности даты, и его нельзя записывать в
   столбец «совместимость» как ✅. Проверка распадается на два независимых теста — формат и
   календарь (см. §10).

**Вывод (исправлен в TASK-002.2).** Совпадение **схемы** выхода builder'а с ожиданиями сервера
доказано статически (имена и порядок 8 колонок). Совместимость **значений** — не доказана: она
зависит от того, какие строки попадут в `daily_metrics`, и подтверждается только интеграционным
тестом на реальном выходе. Поэтому общий статус контракта — не «COMPATIBLE», а
**COMPATIBLE AT MODULE LEVEL / UNVERIFIED AT EXTRACTION INTEGRATION LEVEL** (см. §4.5.3.0 и §4.5.3.6).

#### 4.5.3.5. Дубликаты, даты, TZ, provenance

| Аспект | Фактическое поведение | Вердикт |
|---|---|---|
| Дубликаты payload | `raw_extractions.payload_sha256 UNIQUE` | дедуп на raw-уровне |
| Дубликаты строк daily_metrics | `UNIQUE (shop_no,date,slice_id,dims,metric,transform_version)` | дедуп на уровне БД |
| Дубликаты дат после groupBy slice_id | builder reject `multiple_rows_per_date` | не допускаются |
| Формат даты (уровень 1) | TEXT `YYYY-MM-DD`; проверяется регуляркой на сервере (`sources.ts:121`) и `CHECK ... GLOB` в `001_init.sql` | **PASS** — форма строки |
| Реальность календарной даты (уровень 2) | `isRealCalendarDate()` на сервере (round-trip `Date.UTC`); в `daily_metrics` такой проверки **нет** | **UNVERIFIED для входа**: GLOB пропускает `2026-02-30`, `2026-99-99`; уровень 1 ≠ уровень 2 (см. §10) |
| Timezone | builder не нормализует TZ; `date` — календарная дата | Europe/Moscow **не участвует** (время не хранится) |
| Provenance (строка) | `source_slice_id/dataset_id/run_id` из daily_metrics | ✅ |
| Provenance (датасет) | `DatasetProvenance.{sourceFile,extractionRunIds[],transformVersions[],evidenceStatuses[],dataStatuses[],checksum}` | ✅ полный (из aggregation в builder.ts:120-140) |
| Quality | `evidence_status`/`data_status` в dataset.provenance[] | ✅ |
| Воспроизводимость | `first.dataset.provenance.checksum === second.dataset.provenance.checksum` в cli | ✅ детерминирован (pure function + sort) |

#### 4.5.3.6. Итоговый статус контракта

Статусы разделены по уровням (см. §4.5.3.0). «PASS» здесь означает «доказано предъявленным
доказательством», а не «предполагается работающим».

| Критерий | Уровень | Статус | Примечание |
|---|---|---|---|
| Схема: 8 колонок, имена и порядок | модульный (E1) | **PASS** | литеральная сверка `reports.ts` ↔ `sources.ts:CANONICAL_COLUMNS` |
| Схема `daily_metrics` и natural key | схемный (E2) | **PASS** | прочитана DDL `001_init.sql` |
| NULL value | модульный (E1) | **PASS** | builder reject → canonical не содержит NULL |
| Дубликаты дат | модульный (E1+E2) | **PASS** | UNIQUE в БД + builder reject `multiple_rows_per_date` |
| Формат даты `YYYY-MM-DD` | модульный (E1) | **PASS** | регулярка на обеих сторонах |
| Реальность календарной даты | интеграционный | **UNVERIFIED** | GLOB в `daily_metrics` — не календарная валидация; нужен тест (§10) |
| Provenance (строка) | модульный (E1+E2) | **PASS** | 3 колонки из `daily_metrics` |
| Provenance (датасет) | модульный (E1) | **PASS** | `DatasetProvenance` (builder.ts:120-140) |
| Воспроизводимость checksum | модульный (E1) | **PASS** | `checksumOf` (sha256 по `date\tvalue`), детерминирован |
| Целочисленность `value` | интеграционный | **FAIL при нарушении** | builder пропускает дробные — публикация запрещена (§4.5.3.3) |
| Неотрицательность `value` | интеграционный | **FAIL при нарушении** | отрицательные **остаются** в наборе — публикация запрещена (§4.5.3.3) |
| Extraction Engine (E3) | — | **NOT IMPLEMENTED** | кода нет |
| Adapter/normalizer raw→`daily_metrics` (E4) | — | **SPEC ONLY** | только требования, см. §4.5.3.7 |
| **Общий вердикт** | — | **COMPATIBLE AT MODULE LEVEL / UNVERIFIED AT EXTRACTION INTEGRATION LEVEL** | модульная совместимость доказана; интеграционная — нет |

Построение canonical CSV не требует изменения builder/decision. Условие допуска артефакта к
публикации (см. §4.5.3.3) реализуется **в вызывающем коде/CLI**, а не правкой `builder.ts`:
`fractional_value` и `negative_value` в `validation.issues` блокируют публикацию. Фильтрация на
уровне ingestion — **за рамками** Canonical и **запрещена** без отдельного согласования (§4.6).

#### 4.5.3.7. Требования к будущему adapter/normalizer raw → `daily_metrics` (E4, SPEC ONLY)

Это **спецификация**, а не реализация и не доказательство. Пока она не превращена в код и
интеграционный тест, статус E4 остаётся `UNVERIFIED`, и совместимость Extraction Engine с
Canonical не утверждается. Никакие новые поля и идентификаторы здесь не вводятся: структура
входа/выхода выведена из **уже существующей** DDL `daily_metrics`.

**Вход нормализатора** — результат Extraction Job, то есть строки `raw_extractions`:

| Поле входа `raw_extractions` | Тип/смысл | Обязательность для нормализатора |
|---|---|---|
| `run_id` | INTEGER, FK на `extraction_runs` | обязательно (пробрасывается в `daily_metrics.run_id`) |
| `payload` | TEXT, JSON-ответ Chart Data API | обязательно |
| `payload_sha256` | TEXT, UNIQUE | обязательно (дедупликация) |
| `request_sha256` | TEXT | обязательно, если используется для трассировки запроса |
| `shop_no` | TEXT | обязательно |
| `slice_id`, `dataset_id` | INTEGER | обязательны, если присутствуют в payload запроса |
| `transform_version` | TEXT | обязательно |
| `result_kind` | `'aggregated' \| 'raw'` (вводится §8) | обязательно; по умолчанию `'aggregated'` |

**Выход нормализатора** — строки `daily_metrics`, ровно в схеме `001_init.sql` (16 колонок):
обязательные поля, которые нормализатор **обязан** заполнить, определяются NOT NULL-ограничениями
DDL: `shop_no`, `date`, `slice_id`, `dimension_1`, `dimension_2`, `metric`, `metric_kind`,
`evidence_status`, `data_status`, `transform_version`, `loaded_at`.

**Обязательные поля provenance (не выдуманные — все присутствуют в существующей схеме):**

| Требование | Где закреплено |
|---|---|
| `run_id` (трассировка до extraction run) | `daily_metrics.run_id → extraction_runs(run_id)` |
| `request_sha256`, `source_file` (трассировка до запроса/файла) | колонки `daily_metrics` |
| `transform_version` (версия преобразования) | `daily_metrics.transform_version`, входит в natural key |
| `evidence_status`, `data_status` (качество/статус данных) | CHECK-домены `daily_metrics` |
| дедупликация payload | `raw_extractions.payload_sha256 UNIQUE` |

**Обязательные условия допуска (иначе строку в `daily_metrics` писать нельзя):**

1. `date` — строка формата `YYYY-MM-DD` **и** реальная календарная дата (проверка второго уровня
   обязательна, поскольку GLOB её не выполняет);
2. `value` — либо `NULL` (тогда builder отклонит дату), либо конечное число; **нецелые и
   отрицательные значения должны быть разрешены на этом уровне** (нормализованы или отклонены),
   потому что Canonical их пропускает, а сервер отвергает;
3. `metric_kind`, `evidence_status`, `data_status` — из разрешённых CHECK-доменов;
4. на `(shop_no, date, slice_id, dimension_1, dimension_2, metric, transform_version)` — не более
   одной строки (natural key), иначе builder получит `multiple_rows_per_date`.

Критерий готовности E4 (не выполнен): предъявлен контракт преобразования (вход/выход с полями
выше) **и** интеграционный тест «raw payload → `daily_metrics` → canonical CSV → принят
`server/sources.ts`», включая негативные случаи из §10.

### 4.6. Forecasting (REUSE без изменения бизнес-логики)

Инвентаризация (метод: find/wc/grep, см. §2.2): 94 файла, 16 875 строк, подмодули:
analytics/{adaptive-baseline, backtesting, calendar, canonical-dataset, diagnostics, expansion,
profiling, refresh, semantics}, baselines/, cli/ (16 файлов; 12 подключены как `forecast:*`),
ingestion/, reconciliation/, shadow/, storage/sqlite/{connection,migrations,repositories}/,
interfaces/.

- Публичные контракты: `docs/forecasting/contracts/` (8 md) + implementation-log + shadow-mode
  архитектуры. Атрибуция стадий 3.2–3.4.9.1 прослежена в отчётах `reports/forecasting/`.
- Независимость от структуры DDS: **подтверждена** grep'ом — из `src/forecasting` нет импортов
  `../config|../superset|../phase*|../server`. Единственные исходящие связи:
  1. `import { redactText } from "../../../tools/redact-pii"` — 2 файла (ingestion/importer.ts,
     reconciliation/normalizer.ts). Решение: `tools/redact-pii.ts` + его тест копируются в
     `dsa/src/pii/redact.ts`, импорт меняется только по пути (поведение идентично).
  2. Пути по умолчанию в CLI (`DEFAULT_DB = "data/forecast/forecasting.sqlite"`, output dirs
     `reports/forecasting/...`) —относительные от cwd. После переноса остаются рабочими при
     запуске из корня dsa с теми же относительными путями; параметризуются env без правки логики.
  3. Миграции: `storage/sqlite/migrations/sql/001_init.sql` — self-contained (shops,
     extraction_runs, raw_extractions(payload_sha256 UNIQUE), audit_log, features, forecasts,
     metrics…), применяются `migrations/index.ts` автоматически при open (кроме readonly).
- Тесты: `bun test tests/forecasting` (scripts подтверждены). Данные: тесты строят временные БД
  сами (connection.test, migrations.test, repositories.test) — внешних файлов не требуют;
  обязательный набор для приёмки: все 20+ файлов, минимум — adaptive-baseline-contract,
  backtesting, statistics-contract, canonical-dataset, migrations, repositories, shadow-hardening,
  shadow-mode.
- База эквивалентности: закоммиченные `reports/forecasting/stage-3.*` JSON (metrics,
  variant-comparison, stability-summary). Приёмка: повторный прогон на тех же входах даёт
  бит-идентичные normalized checksums (механизм reproducible-check уже в тестах 3.3.5).
- ЗАПРЕТ соблюдён: ни одна формула/порог/контракт не меняются; массовый перенос выполняется
  отдельным заданием TASK-003+.

---

## 5. Target Architecture

```
dsa/
├── apps/
│   └── extension/                 # Chrome MV3 (REFACTOR из darkStore)
├── packages/
│   └── superset-core/             # TS, dual-build: ESM (Bun/Node) + IIFE (content script)
├── configs/
│   └── vkusvill-prod.json         # instance IDs: base url, dashboard/datasource/slice ids
├── src/
│   ├── config.ts                  # env loader (по образцу DDS, без паролей в памяти логов)
│   ├── superset-client/           # src/superset.ts из DDS (пагинация, retry, PaginationError)
│   ├── catalog/                   # CatalogStore + sync + lineage + ids (source_id/discovery_id)
│   ├── api/                       # Hono local API (REUSE каркаса + будущие job-routes)
│   ├── discovery/                 # DISCOVERY REQUEST: выбор оператора → job spec (новый, тонкий)
│   ├── extraction/                # оркестрация jobs, checkpoint/resume, raw storage
│   ├── raw/                       # хранение ответов Superset (payload + sha256 + run id)
│   ├── canonical/                 # Canonical Dataset (REUSE из forecasting/analytics)
│   ├── forecasting/               # 1:1 перенос (REUSE)
│   ├── pii/                       # redact-pii (перенос из tools/)
│   └── shared/                    # time-series/date helpers (extracted, behavior-preserving)
├── tests/                         # зеркальная структура: forecasting/, server/, canonical/, catalog/
├── scripts/                       # аудит-скрипт документов (TASK-002)
└── docs/                          # MIGRATION_AUDIT.md + переносимые reference-документы
```

Границы ответственности (без искусственных слоёв):
- **Discovery** = составление запроса (какие объекты/диапазоны нужны) из выбора оператора; не
  трогает сеть.
- **Extraction** = жизненный цикл Extraction Job (state machine, checkpoint, retry), делегирует
  выполнение расширению; не знает про Forecasting.
- **Raw Storage** = неизменяемые ответы + provenance (run_id, payload_sha256); единственная
  запись «сырья». Chart Data API результаты помечаются как *aggregated series*, НЕ raw rows,
  пока источник не подтверждён (см. Risk R4 и Open Question Q1).
- **Catalog** = версии/связи объектов; читает сырьё discovery-ответов, пишет каталог; от
  phase-скриптов не зависит (переносимая часть изолирована).
- **Canonical** = согласованный daily dataset из каталога/raw; детерминирован, readonly к БД.
- **Forecasting** = baselines/backtesting/shadow поверх canonical; единственный потребитель
  canonical CSV/БД; ничего не знает про Extension/API.
- **Workbench (UI)** = INVESTIGATE: на этапе TASK-002 не проектируется; операторский выбор
  допускается через popup extension + CLI, пока UX-требования не зафиксированы.

Поток данных: Extension → Local API (jobs) → Raw → Catalog → Canonical → Forecasting.
Никаких циклов. Направление Canonical↔Forecasting проверено grep'ом импортов и **требует точной формулировки**:
`src/forecasting/analytics/canonical-dataset/*` импортируется **только** из `src/forecasting/cli/canonical.ts`
(единственный потребитель внутри forecasting). Остальной forecasting-код (`analytics/expansion`,
`analytics/adaptive-baseline`, `cli/{calendar,diagnostics,error-*,history,shadow}`) **не импортирует**
модуль canonical-dataset, а читает его **выходной артефакт** — CSV — через чистую функцию
`readCanonicalCsv()` из `analytics/expansion/history-builder.ts`. То есть связь Forecasting→Canonical
существует как **data-dependency (через файл-артефакт)**, а не как code-import; code-import канонического
модуля из forecasting отсутствует. Это подтверждает переносимость Canonical как отдельного модуля:
достаточно сохранить контракт выходного CSV (см. §4.5), а не воспроизводить граф импортов.

**Ответственность `analytics/expansion/history-builder.ts` (определена в TASK-002.2 по реальным
потребителям; файл НЕ переносится в `src/canonical/` автоматически).** Полный список потребителей
получен `grep` по репозиторию и подтверждён чтением:

| Потребитель | Что берёт из `history-builder` |
|---|---|
| `analytics/expansion/index.ts` | `buildExpandedHistory`, `profileHistory`, `readCanonicalCsv` (re-export) |
| `analytics/expansion/history-reconciliation.ts` | через `./types` и экспорт модуля |
| `analytics/adaptive-baseline/experiment.ts`, `multi-horizon.ts`, `stability.ts` | `readCanonicalCsv` |
| `cli/{backtest,calendar-backtest,calendar,diagnostics,error-diagnostics,error-validation,history,shadow}.ts` | `readCanonicalCsv` (и `buildExpandedHistory`/`profileHistory` в `history.ts`) |
| `server/sources.ts` | `readCanonicalCsv` (единственная точка чтения canonical CSV сервером) |
| `tests/forecasting/*` | через публичные экспорты expansion |

Вывод: `history-builder.ts` — это **потребитель** canonical CSV внутри forecasting (плюс
расширение истории и профилирование), а не часть Canonical. Он:
- **остаётся** в `src/forecasting/analytics/expansion/` и переносится вместе с Forecasting (этап 6);
- **не** переезжает в `src/canonical/`, иначе канонический модуль начал бы зависеть от
  ingestion-слоя forecasting (`history-builder.ts` импортирует `../../ingestion/artifact-reader`,
  см. §6) — это развернуло бы разрешённое направление импортов из §4.5.2;
- остаётся единственным местом, где читается CSV-контракт, поэтому изменение этого контракта
  затрагивает ровно один файл forecasting и один файл сервера.

---

## 6. Dependency Map

Внутренние критические связи (все подтверждены grep/чтением):

| Источник связи | Назначение | Тип | Комментарий для переноса |
|---|---|---|---|
| inject.js / bridge.js / history.js / index.html / ds_snapshot.cjs | superset-core.js | прямой импорт window/global | заменить на бандл пакета |
| chrome-extension/superset-core.js ← root copy | дубликат | копия файла | ликвидировать (один исходник) |
| src/server/services/read-models.ts | src/forecasting/shadow/{pipeline,store} | импорт кода | **главная скрытая связь API↔Forecasting**; при переносе API обязателен перенос shadow-подмодуля (уже входит в пакет Forecasting) |
| src/server/sources.ts | src/forecasting/analytics/expansion/history-builder.readCanonicalCsv | импорт кода (сам CSV — data-dependency) | canonical CSV-контракт API↔Canonical; чтение выполняется кодом forecasting, не модулем canonical |
| tests/server/* | src/web/api/client.ts | импорт кода | клиент min-набора входит в перенос API |
| src/forecasting/analytics/canonical-dataset | ../profiling/{read-only,metrics-profile,report}, ../semantics/metric-registry | импорт кода | **четыре** внешних спецификатора едут вместе с canonical или в shared (перепроверено в TASK-002.2, см. §4.5.2) |
| src/forecasting/{analytics/expansion,cli/*,server} | analytics/expansion/history-builder.readCanonicalCsv | импорт кода | единственная точка чтения canonical CSV; остаётся в forecasting (см. §5) |
| src/forecasting/analytics/expansion/history-builder.ts | ../../ingestion/artifact-reader | импорт кода | **внутренняя связь forecasting** (expansion → ingestion); подтверждает, что history-builder нельзя переносить в canonical |
| src/forecasting/cli/canonical.ts | analytics/canonical-dataset + profiling/read-only | импорт кода | пути по умолчанию → config |
| src/forecasting/{ingestion,normalizer} | tools/redact-pii.ts | импорт кода | копия в src/pii, путь-правка |
| src/phase1-4/* | src/superset.ts, src/config.ts, ./utils.ts | импорт кода | superset client/config → отдельные модули DSA; utils инлайн |
| src/store.ts (CatalogStore) | bun:sqlite | рантайм | без изменений |
| migration 001_init.sql | таблицы forecasting | схема | авто-миграция при открытии store |

Внешние зависимости: `hono` (API), `bun:sqlite`, `node:fs/path`, `vite` (только web/UI —
Investigate), browser APIs в extension. npm-зависимостей у forecasting — ноль (важно для
переносимости).

Зависимости тестов от данных: tests/forecasting — self-contained (tmp БД); tests/server —
FIXTURES в самих тестах + отсутствие реальных путей требуется (проверено: ENOENT трактуется как
not_available); sqlite-readonly.test — пропускается без БД (нужен генератор каталога в dsa);
aggregates live-тесты — сеть/сессия (не переносятся как gate).

Блокирующие для независимого переноса: server→forecasting(shadow), canonical→profiling/semantics
(четыре спецификатора, включая `profiling/report`), forecasting→tools/redact-pii. Все три
устраняются включением переносимых единиц в соответствующие целевые модули (не изменением логики).

Разделение видов связи (терминология TASK-002.2, см. §4.5.2):
- **code-dependency** — `read-models.ts → shadow/{pipeline,store}`; `canonical-dataset → profiling/*, semantics/*`;
  `ingestion|reconciliation → tools/redact-pii`; внутренняя связь forecasting `expansion → ingestion/artifact-reader`.
- **data-dependency (через CSV-артефакт)** — `forecasting/** → canonical CSV`; `server/sources.ts → canonical CSV`.
  Реализуется вызовом `readCanonicalCsv()`; модуль `canonical-dataset` при этом **не импортируется**.
- **разрешённое направление после миграции** — только `forecasting → canonical`, `forecasting → shared`,
  `canonical → shared`, `api → forecasting`; обратные рёбра запрещены (§4.5.2).

---

## 7. Migration Sequence

Порядок подтверждён зависимостями §6; отклонений от предложенного порядка нет, кроме
уточнения: перенос Hono API возможен только после Forecasting-shadow-подмодуля — поэтому
этапы 4 и 6 выполняются так: 4a каркас API (routes/app/api/security — без read-models), затем
6 forecasting, затем 4b read-models поверх перенесённого shadow. Обоснование: read-models.ts
импортирует forecasting/shadow напрямую (подтверждено чтением), иначе этап 4 невозможно
протестировать без half-копий.

### Этап 1. Superset Core (package)
- Входные зависимости: только исходник `superset-core.js` (darkStore, commit 40f64e5).
- Состав: TS-порт функций 1:1; config-объект для ID/METRICS/BASE; fixtures из
  `reports/har-sync-audit/har-chartdata.json` (DDS, закоммичен) для aggregateRows/toSnapshot;
  esbuild IIFE-бандл + ESM.
- Артефакты: `packages/superset-core/{src,test,dist}`, `configs/vkusvill-prod.json`.
- Тесты: unit на каждую функцию; property-тест дат (mondayOf/weekDates); golden-тест:
  одинаковый вход old-JS vs new-TS даёт идентичный snapshot/mapToForm (сравнение JSON.stringify).
- Критерии приёмки: golden равенство; сборка ESM и IIFE; ноль хардкод-ID вне config; CI `bun test`.
- Остановка: расхождение golden → стоп, анализ (не «починить формулой»).
- Откат: package автономен — удалить директорию.

### Этап 2. Browser Extension
- Входные зависимости: пакет этапа 1; исходники chrome-extension/*.
- Состав: перенос structure; манифест-config (host allowlist вынесен, но значения в builds);
  замена локальной копии core на бандл; новые сообщения `DSA_JOB_*` (draft протокол из §4.1);
  machine-readable auth-error codes.
- Артефакты: `apps/extension/`, README по установке и «Allow access to file URLs».
- Тесты: smoke e2e (puppeteer/playwright — новая dev-зависимость, обоснование: нет иного способа
  тестировать MV3); unit для message router (mock chrome.*).
- Критерии приёмки: pull одного дня и пакета недель повторяет поведение current build на живой
  сессии; cookies/заголовки не покидают вкладку Superset (аудит кода + перехват трафика locally);
  extension не обращается в DSA чаще heartbeat-интервала.
- Остановка: любой признак утечки сессионных данных в канал DSA.
- Откат: версия 0.1.1 остаётся в darkStore.

### Этап 3. SQLite Catalog
- Входные зависимости: `src/store.ts`, `catalog-sync.ts`, `superset.ts`, `config.ts` (DDS).
- Состав: схема + миграционный runner (по образцу forecasting migrations); sync с
  checkpoint/resume; lineage из model.ts; таблица versions; ids.ts (source_id/discovery_id).
- Артефакты: `src/catalog/`, fixtures-каталог (генерируется из har-inventory.json).
- Тесты: sqlite-readonly (3 сценария DDS) + new: resume-after-crash (обрыв на N-й странице),
  partial failure, повторный запуск идемпотентен (counts равны).
- Критерии приёмки: все тесты зелёные на tmp-БД; две страницы одинаковых данных не плодят дубли
  (PK respected); schema documented in code comments.
- Остановка: невозможность воспроизвести checkpoint-семантику без правок wire-format.
- Откат: каталог съёмный (ничего выше пока не зависит).

### Этап 4a. Hono Local API (каркас)
- Входные зависимости: этап 3 (для будущих job-сущностей) формально не нужен; нужен лишь api-слой.
- Состав: перенос app/api/routes-security/health; parametrize shop/metric paths through config;
  тестовый harness из tests/server переносится целиком.
- Артефакты: `src/api/`, `tests/server/`.
- Тесты: hardening suite (Host/Origin/405/error contract) обязан пройти без изменений ожиданий.
- Критерии приёмки: bind только loopback; allowlist-тесты зелёные; /api/health ok.
- Остановка: любое изменение security-семантики (например, ослабление origin-правил) — только
  отдельным согласованным изменением.
- Откат: удаление src/api.

### Этап 4b. Read-models API
- Входные зависимости: этап 6 (shadow-подмодуль) — выполняется после него.
- Состав: sources.ts + read-models.ts с перенацеленными путями (shop registry); endpoints
  overview/history/coverage/shadow сохраняются контракты ok/not_available/error.
- Тесты: ui-3.test.ts + api.test.ts против fixture CSV/JSONL.
- Критерии приёмки: checksum/meta соответствуют DDS-контракту; отсутствующий файл →
  SOURCE_NOT_AVAILABLE, не 500.
- Откат: маршруты отключаются конфигом.

### Этап 5. Canonical Dataset
- Входные зависимости: этап 3 (ids), общие дата-утилиты (shared).
- Состав: перенос 9 файлов + cli в `src/canonical/`; **четыре** внешних импорта → leaf-копии и
  `src/shared/` (см. §4.5.2); decision config-override; golden-тест на stage-3.2 artifact;
  **gate публикации** (см. §4.5.3.3) — не алгоритм, а условие допуска артефакта к публикации.
- Артефакты: `src/canonical/`, `tests/canonical/`.
- Тесты: canonical-dataset.test.ts переносится без правок ожиданий; golden reconcile против
  `reports/forecasting/stage-3.2/canonical-dataset-summary.json`; негативные тесты N1-N9 из §10
  (дробное/отрицательное значение; даты `2026-02-30`, `2026-99-99`, `2025-02-29`).
- Критерии приёмки: тот же canonical CSV (sha256 нормализованных точек совпадает с DDS-отчётом)
  на том же входе; коды выхода CLI 0/1/2/3 сохранены; при `fractional_value`/`negative_value`
  артефакт не публикуется, а `quality_status=conditional` не трактуется как разрешение.
- Остановка: расхождение golden checksum — искать источник неопределённости (generatedAt?), не менять builder.
- Откат: удаление модуля, forecasting-этап откладывается.
- Явно **вне** этапа: `analytics/expansion/history-builder.ts` в `src/canonical/` не переносится
  (обоснование по потребителям — §5); его перенос выполняет этап 6.

### Этап 6. Forecasting
- Входные зависимости: этап 5 (входные данные), src/pii (копия redact).
- Состав: FILE-FOR-FILE перенос `src/forecasting` + `tests/forecasting` + подключение `src/pii`;
  никаких содержательных правок кроме путей импорта redact-pii (2 файла) и env-дефолтов CLI;
  scripts секция package.json переносится целиком (`forecast:*`).
- Артефакты: `src/forecasting/`, `tests/forecasting/`.
- Тесты: `bun test tests/forecasting` — полный набор обязателен.
- Критерии приёмки: (1) все тесты зелёные; (2) contract-тесты (adaptive-baseline-contract,
  statistics-contract, contracts.test) без diff ожиданий; (3) эталонный прогон backtest на fixture
  даёт metrics, совпадающие с `reports/forecasting/stage-3.4.5/variant-comparison.json`
  (tolerance: bit-identical для deterministic-частей); (4) grep запрещённых правок (формулы/пороги)
  пуст.
- Остановка: ЛЮБАЯ необходимость изменить алгоритм ради прохождения теста → эскалация, работы
  останавливаются.
- Откат: коммит переноса revert'ится целиком (паттерн: один squash-коммит на перенос).

### Этап 7. Интеграция
- Входные зависимости: этапы 1–6.
- Состав: Discovery Request → Extraction Job (endpoints §4.4) между API и Extension; wiring
  Raw→Catalog→Canonical; pairing token flow; сквозной сценарий «один день shop X».
- Тесты: e2e на mock-extension (HTTP-stub вместо браузера) + manual live-session checklist.
- Критерии приёмки: job completed с partial-retry; canonical CSV regenerated; forecast rerun
  reproduces previous metrics; в логах нет секретов (grep gate).
- Откат: интеграционные таблицы/migraции версионируются; feature-flag `DSA_JOBS_ENABLED=false`.

---

## 8. Security Model

- **Браузерная авторизация**: вся аутентификация к Superset живёт исключительно в контексте
  вкладки Superset (cookies httponly недоступны другим origin; csrf — не httpOnly, читается
  страницей Superset и используется in-tab). DSA никогда не запрашивает и не хранит cookies,
  пароли, access tokens. Текущее поведение inject.js этому соответствует (подтверждено чтением);
  новое — обязательно проходит review на предмет «заголовки не покидают tab».
- **Границы доверия Extension ↔ Local API**: loopback-канал защищается pairing token
  (одноразовый, генерируется DSA, вводится оператором в popup один раз, хранится в
  chrome.storage.session — не persist; передаётся заголовком `X-DSA-Token`). Local API не
  принимает запросов без token (кроме /api/health).
- **Local API binding**: строго `127.0.0.1` (код проверяет факт bind и умирает иначе —
  переносится как есть). `0.0.0.0` запрещён без письменного обоснования и отдельного ADR.
- **Origin validation / Host allowlist**: перенимаются из app.ts полностью; расширение —
  исключение как non-browser client (token-auth), остальные origins отвергаются.
- **Запрет сохранения cookies/tokens в DSA**: rule-of-record; CI-grep на слова cookie/token
  в сетевом коде extension→DSA (эвристика, дополняется review).
- **Защита логов**: контракт R6 (код ошибки + eventId, без тела/URL-параметров/SQL); в DSA
  расширяется: payload Superset в логи не пишется, в raw-storage попадает только в
  специально отведённое место с SHA-provenance.
- **Ограничения API-команд**: Extension выполняет только allowlist операций (chart data query,
  metadata list/get). Произвольный URL от Local API отвергается (shape validation: endpoint
  enum + параметры из белого списка). SQL Lab и произвольный SQL — не используются вообще;
  подтверждено: ни в darkStore, ни в переносимой части DDS запросов к sql_json/query-execution
  endpoint'ам нет (grep по переносимым файлам).
- **Chart Data API ≠ raw rows**: ответы содержат агрегированные ряды (query_mode aggregate).
  В схеме raw_extractions добавляется колонка result_kind ('aggregated'|'raw') со значением
  'aggregated' до подтверждения обратного (Open Question Q1).
- **PII**: redact-pii переносится; inventory `reports/code-review/pii-tracked-inventory.json`
  служит списком паттернов; перед публикацией любых отчётов DSA прогон `pii:redact` аналога.

## 9. Risk Register

| № | Риск | Вероятность | Влияние | Обнаружение | Снижение |
|---|---|---|---|---|---|
| R1 | Изменение Chart Data API / payload format в обновлении Superset | Средняя | Высокое | golden-тесты aggregateRows падают; не-JSON в inject | fixtures-пакет из HAR; version sniffing в config; слой query-builder изолирован в superset-core |
| R2 | Истечение браузерной сессии во время Extraction Job | Высокая | Среднее | auth-error codes (401/403/redirect) | job pause + resume prompt; checkpoint на уровне дня (как pullWeeks) |
| R3 | Недостаточные права пользователя на дашборд/datasource | Низкая | Среднее | пустой ответ aggregateRows («Superset вернул пустой ответ») | pre-flight probe запросов; ясное сообщение popup |
| R4 | Агрегированные данные ошибочно считаются raw rows | Средняя | Высокое (ложная уверенность аналитики) | code review, схема result_kind | маркировка aggregated по умолчанию; канонический CSV содержит quality_status |
| R5 | Большие ответы API (row_limit 1000, недели×магазины) | Средняя | Среднее | timeouts, memory spikes | пагинация по дням (уже в pullWeeks), chunked raw storage, row_limit конфиг |
| R6 | Изменение схемы данных Superset (метрики, колонки) | Средняя | Высокое | validation issues в canonical; METRICS mismatch | METRICS в config; validation.report ловит unknown columns; регрессия на fixtures |
| R7 | Частичное завершение Extraction Job | Высокая | Среднее | job status partial (поле уже предусмотрено quality_status в raw-scheme) | skip-and-continue семантика (как results.push только ok-дней); retry endpoint |
| R8 | Повторное выполнение задания → дубли | Средняя | Среднее | уникальность payload_sha256 | UPSERT по natural key + dedupe test (etap 6 repos) |
| R9 | Потеря связи с Extension (SW dormant, вкладка закрыта) | Высокая | Среднее | timeout heartbeat | re-handshake pairing; job stays pending; DETECTING via tabs query (уже в background.js) |
| R10 | Несовместимость версий зависимостей (bun/hono/vite; двойной lock в DDS) | Низкая | Среднее | install/build CI | единый bun.lock в dsa; hono pin ^4.13.21 из DDS |
| R11 | Изменение путей к данным Forecasting (cwd-relative defaults) | Высокая | Низкое | CLI ENOENT | env-переменные DSA_* c прежними дефолтами; acceptance-прогон CLI из корня dsa |
| R12 | Нарушение воспроизводимости результатов (generatedAt, locale, TZ) | Средняя | Высокое | golden checksum mismatch | freeze-now параметры CLI (--now), TZ Europe/Moscow фиксирован в sources; reproducibility-test переносится |
| R13 | Разрастание scope: соблазн «починить» Forecasting при переносе | Средняя | Высокое | diff review (только path-changes допустимы) | запрет задачи; squash-перенос с автоматической проверкой «no logic diff» (difflib whitelist путей) |

## 10. Migration Acceptance Criteria

Сводка проверяемых критериев по этапам (детали — в §7):

| Этап | Критерий приёмки (binary check) |
|---|---|
| 1 Superset Core | golden- equivalence old/new на fixture HAR; bun test зелёный; dist-бандл грузится как content script (smoke в chrome) |
| 2 Extension | parity live-pull (тот же день/shop → тот же snapshot, кроме pulled_at); security audit чек-лист подписан; e2e smoke зелёный |
| 3 Catalog | resume-crash test; idempotency re-run; readonly-тесты DDS без изменений ожиданий |
| 4 API | hardening-тесты DDS проходят unchanged; 405/allowlist контракты сохранены; shop-parametrization |
| 5 Canonical | canonical CSV sha256 == DDS baseline на том же входе; exit codes 0/1/2/3; **gate публикации**: при `fractional_value`/`negative_value` артефакт не публикуется (см. ниже) |
| 6 Forecasting | bun test tests/forecasting зелёный; contract-tests без diff; эталонный backtest == stage-3.4.x reports; diff-review: только пути/импорты |
| 7 Integration | сквозной e2e job→raw→catalog→canonical→forecast на mock extension; лог-скан секретов пуст; rollback drill выполнен |

Общий gate каждого этапа: `git diff` исходных репозиториев пуст (darkStore и DDS не изменились).

**Обязательные негативные тесты (добавлены в TASK-002.2).** Позитивных проверок недостаточно:
именно негативные сценарии закрывают разрывы §4.5.3.4. Все они выполняются на этапе 5 (и повторно
на этапе 7 как интеграционные):

| № | Вход | Ожидаемый результат |
|---|---|---|
| N1 | `value = 1.5` (дробное) | canonical CSV **не публикуется**; в отчёте issue `fractional_value`; `quality_status=conditional` **не** является разрешением; серверный валидатор такого значения не увидит |
| N2 | `value = -3` (отрицательное) | canonical CSV **не публикуется** (значение осталось бы в `observations` — см. §4.5.3.3) |
| N3 | `value = 0` | публикуется; `^\d+$` проходит |
| N4 | дата `2026-02-28` | валидна (формат **и** календарь) |
| N5 | дата `2026-02-30` | **не** валидна по календарю, хотя проходит GLOB; отклонить до записи в `daily_metrics` |
| N6 | дата `2026-99-99` | **не** валидна по календарю, хотя проходит GLOB; отклонить |
| N7 | дата `2024-02-29` | валидна (високосный год) |
| N8 | дата `2025-02-29` | **не** валидна (не високосный год); отклонить |
| N9 | интеграционный: `daily_metrics` → canonical CSV → `server/sources.ts:readHistory()` | принимается без `DATA_SOURCE_CORRUPTED` (это и есть критерий готовности E4, §4.5.3.7) |

Тесты N5-N8 реализуются в двух независимых наборах: проверка **формата** (`/^\d{4}-\d{2}-\d{2}$/`)
и проверка **реальности календарной даты** (round-trip). SQLite `GLOB` **не считается** календарной
валидацией и не может закрывать N5-N8.

## 11. Open Questions

| № | Вопрос | Почему нельзя решить сейчас |
|---|---|---|
| Q1 | Является ли какой-либо интересующий объект источником настоящих raw rows (vs агрегат Chart Data API)? | Требуется живой probe datasets endpoint'а с оператором; код darkStore показывает только агрегированный путь |
| Q2 | Нужен ли `dss_id` для совместимости с внешним DSS? | В коде DDS носителя термина нет; потенциальный consumer не описан |
| Q3 | Судьба Web UI (`src/web`) — переносить как Workbench-стартер или проектировать заново? | Нет утверждённых UX-требований оператора; объём неизвестен |
| Q4 | Pairing token: способ ввода (popup field vs clipboard deep-link) и хранения (storage.session lifetime)? | Зависит от политик установки extension в организации оператора |
| Q5 | Допустимо ли хранить снапшоты Superset в chrome.storage.local (сейчас localStorage страницы)? | Вопрос комплаенса по данным компании; кода-носителя политики нет |
| Q6 | Полный ли набор phase-скриптов EXCLUDE? Возможны valuable проверки (pii, har audit) | Требуется отдельный обзор ценности каждого отчёта vs поддержки кода |
| Q7 | Производительность pullWeeks (последовательный 1-day fetch × 42) приемлема ли для DSA-объёмов? | Нужен замер на живой сессии |
| Q8 | Конфигурация нескольких магазинов/дашбордов: 7745 зафиксирован в canonical decision и server sources. Registry shops — формат? | Проектное решение на этапе интеграции |

---

Документ подготовлен в рамках TASK-002. Перенос кода не начинался. Следующий шаг — ревью
отчёта заказчиком, затем TASK-003 (Этап 1: packages/superset-core).
