# TASK-002.2 — Отчёт о финализации аудита миграции

**Объект проверки:** коммит `2c78096f0b70d85c3342c2064bb7a671f74ae501` («one step») в репозитории `dsa`.
**Дата:** 2026-11-29. **Статус документов:** DRAFT (сохранён; ожидает утверждения владельца проекта).
**Характер работы:** исключительно документационная и проверочная. Код из darkStore/DDS не переносился;
алгоритмы Forecasting, Canonical Builder и бизнес-логика источников не изменялись.

**Изменённые/добавленные файлы:**

| Файл | Характер |
|---|---|
| `MIGRATION.md` | уточнения для достоверности (6 правок фактов + новые разделы) |
| `docs/MIGRATION_AUDIT.md` | переработан под актуальный граф зависимостей |
| `scripts/audit-migration-docs.sh` | исправлены все 7 обязательных замечаний + 1 дополнительное |
| `scripts/tests/test-audit-migration-docs.sh` | **новый** — 10 изолированных сценариев |
| `docs/TASK-002.2-REPORT.md` | **новый** — этот отчёт |

---

## 1. Исправленные замечания

### 1.1. Согласовать Canonical / Forecasting (задание §1)

| Замечание | Что сделано | Доказательство |
|---|---|---|
| Повторно проверить импорты в DDS | Сплошное извлечение импортов по `analytics/canonical-dataset/**`, `analytics/expansion/**`, `analytics/adaptive-baseline/**`, `cli/**`, `server/sources.ts` | §2.1 отчёта; §A.1 `docs/MIGRATION_AUDIT.md` |
| Обновить `MIGRATION_AUDIT.md`, чтобы он не противоречил `MIGRATION.md` | Документ переписан: граф зависимостей, виды связи и направления импортов приведены к фактическому состоянию кода | `docs/MIGRATION_AUDIT.md` §A |
| Указать отдельно code-dependency, data-dependency через CSV и направление разрешённых импортов | Добавлена таблица видов связи и блок «Направление разрешённых импортов после миграции» | `MIGRATION.md` §4.5.2, §6; `MIGRATION_AUDIT.md` §A.2 |
| Не перемещать `history-builder.ts` автоматически | Ответственность определена по фактическим потребителям (grep + чтение); перенос в `src/canonical/` **запрещён** с обоснованием (тянет `ingestion/artifact-reader`, развернул бы направление импортов) | `MIGRATION.md` §5 (таблица потребителей), §7 этап 5 |

**Найденное и исправленное расхождение (A-1).** `MIGRATION.md` §3 и §4.5.2 утверждали «три внешние
зависимости Canonical». Фактически их **четыре**: не был учтён `../profiling/report` (`toCsv`,
импортируется в `reports.ts`). Список приведён к коду в §3, §4.5.1, §4.5.2 и §6.

### 1.2. Исправить Raw→Canonical (задание §2)

| Замечание | Что сделано |
|---|---|
| Разделить доказательства совместимости | Введены четыре независимых предмета: **E1** существующий DDS Canonical Builder, **E2** существующий формат `daily_metrics`, **E3** новый DSA Extraction Engine, **E4** будущий adapter/normalizer raw → `daily_metrics` (`MIGRATION.md` §4.5.3.0) |
| Общий статус | Установлен ровно: **COMPATIBLE AT MODULE LEVEL / UNVERIFIED AT EXTRACTION INTEGRATION LEVEL** |
| Не утверждать совместимость Extraction Engine с Canonical | Явный запрет формулировки до предъявления контракта преобразования и интеграционного теста (N9) |
| Зафиксировать структуру входа нормализатора и обязательные поля provenance | `MIGRATION.md` §4.5.3.7: вход — поля `raw_extractions`; выход — существующая DDL `daily_metrics`; provenance: `run_id`, `request_sha256`, `source_file`, `transform_version`, `evidence_status`, `data_status`, `payload_sha256 UNIQUE` |
| Не придумывать новые поля и идентификаторы | Все перечисленные поля присутствуют в `001_init.sql`; новых сущностей не введено (проверено построчным чтением DDL) |

### 1.3. Исправить fractional values (задание §3)

| Замечание | Что сделано | Подтверждение кодом |
|---|---|---|
| Зафиксировать требование серверного валидатора | «Только десятичные неотрицательные целые» | `sources.ts:161` `DECIMAL_UNSIGNED_INTEGER = /^\d+$/`; применяется на `:105`; дополнительно `Number.isSafeInteger` и `>= 0` на `:107-109` |
| Запретить публикацию canonical CSV при `fractional_value` | Введён «gate публикации» | `MIGRATION.md` §4.5.3.3 (блок «Правило публикации»), §7 этап 5, §10 |
| Не считать `quality_status=conditional` разрешением | Прямо записано как запрет | `MIGRATION.md` §4.5.3.3 |
| Добавить негативный тест | **N1** в критериях приёмки | `MIGRATION.md` §10 |
| Не менять алгоритм Canonical Builder | Ограничение реализуется в вызывающем коде как условие допуска артефакта, `builder.ts` не правится | `MIGRATION.md` §4.5.3.3, §4.5.3.6 |

**Дополнительно найдено (C-1).** `MIGRATION.md` §4.5.3.3 утверждал, что при `row.value < 0`
происходит «reject» с `rejectedRows++`. Это **не соответствует коду**: в `builder.ts:75-78` нет ни
`continue`, ни `rejectedRows++`, поэтому отрицательное значение **остаётся** в `observations` и лишь
помечает датасет `blocked`. Поскольку сервер отвергает `-3` регуляркой `^\d+$`, публикация при
`negative_value` теперь также запрещена, и тест **N2** добавлен в §10.

### 1.4. Исправить проверку дат (задание §4)

| Замечание | Что сделано |
|---|---|
| Разделить формат `YYYY-MM-DD` и реальность календарной даты | Разделены два уровня: формат (`001_init.sql:68` GLOB; `sources.ts:121` regex) и календарь (`sources.ts:31-36` `isRealCalendarDate`, round-trip `Date.UTC`) |
| Добавить тесты | **N4** `2026-02-28`, **N5** `2026-02-30`, **N6** `2026-99-99`, **N7** `2024-02-29`, **N8** `2025-02-29` — `MIGRATION.md` §10 |
| Не считать GLOB полноценной календарной валидацией | Прямо записано в §4.5.3.4, §4.5.3.5, §10; столбец «совместимость», где GLOB выдавался за календарную проверку, переписан |

### 1.5. Исправить `audit-migration-docs.sh` (задание §5)

| № | Замечание | Что сделано |
|---|---|---|
| 1 | Имена переменных `DSA_DARKSTORE_ROOT`, `DSA_DDS_ROOT` | Сообщение об UNVERIFIED собиралось как `DSA_${name}_ROOT` (`name` = `darkStore`/`dds`) и предлагало несуществующие имена. Исправлено; добавлена проверка валидности значения |
| 2 | Проверка абсолютных Windows-путей; не подавлять ошибки grep через `wc` | Было `grep ... 2>/dev/null \| wc -l` — код возврата grep терялся. Введены `run_grep`/`run_grep_o`, сохраняющие `GREP_RC` **до** подсчёта; подсчёт без `wc`; `GREP_RC > 1` ⇒ UNVERIFIED |
| 3 | Проверять реальные Markdown-ссылки; документировать ограничения regex-парсера | Ограничения печатаются скриптом и описаны в шапке (вложенные скобки, `)` в title, reference-ссылки, autolink, HTML `<a>`, `\)`). Разделено разрешение от каталога документа и fallback от корня; fallback помечается WARN |
| 4 | Разделить PASS, PASS WITH WARNINGS, UNVERIFIED, FAIL | Четыре различимых статуса с кодами 0 / 3 / 2 / 1 |
| 5 | Не возвращать PASS при обязательных UNVERIFIED | При обязательном UNVERIFIED итог — `UNVERIFIED`, exit 2 |
| 6 | Сохранить кроссплатформенность | bash 3.2+ (без ассоциативных массивов, `mapfile`, GNU-ключей); без временных файлов; проверено на Git Bash 5.3 |
| 7 | Не добавлять жёсткие абсолютные пути | Всё через `DSA_AUDIT_ROOT`, `DSA_DARKSTORE_ROOT`, `DSA_DDS_ROOT`, `DSA_SOURCE_SEARCH_ROOT`, `DSA_SOURCE_SEARCH_DEPTH`; самопроверка скрипта через размеченную область `AUDIT-PATTERN-REGION-*` (старое подавление `grep -v ... grep` удалено) |
| 8 | *(дополнительно)* | Сверка HEAD найденного репозитория с SHA из документов — иначе проверка «чистоты» не того клона давала ложный PASS |

### 1.6. Достоверность числовых утверждений (дополнительно)

| Замечание | Было | Стало |
|---|---|---|
| G-1 | §2.2/§3/§4.6: «95 файлов» в `src/forecasting` | **94** (`find src/forecasting -name "*.ts" \| wc -l`, сверено с `git ls-files`); 16 875 строк подтверждены |
| G-2 | §4.6: «cli/ (14 скриптов)» | **16** файлов, из них 12 подключены как `forecast:*` |

---

## 2. Проверенные исходные файлы и команды

### 2.1. Файлы DDS (baseline `099f37b2588c2c1cb821faabf81d507f14f14818`, `D:/soft/bun/stat/dds`)

| Файл | Зачем прочитан |
|---|---|
| `src/server/sources.ts` (258 строк, прочитан целиком) | `CANONICAL_COLUMNS`, `isRealCalendarDate`, `DECIMAL_UNSIGNED_INTEGER`, проверки строк CSV |
| `src/forecasting/analytics/canonical-dataset/builder.ts` | правила `null_value`, `negative_value`, `fractional_value`, `multiple_rows_per_date`, `quality` |
| `src/forecasting/analytics/canonical-dataset/reports.ts` | `canonicalCsv()` — состав и порядок 8 колонок |
| `src/forecasting/analytics/canonical-dataset/{validation,source-loader,selection,decision,index,types,reconciliation}.ts` | внешние импорты, замена leaf-утилит |
| `src/forecasting/analytics/expansion/history-builder.ts` | `readCanonicalCsv()` и импорт `../../ingestion/artifact-reader` |
| `src/forecasting/analytics/profiling/report.ts` | `toCsv()` (RFC-4180) |
| `src/forecasting/storage/sqlite/migrations/sql/001_init.sql` | DDL `daily_metrics`, CHECK-домены, `GLOB` для `date` |
| `src/forecasting/cli/canonical.ts` | импорты CLI, пути по умолчанию |
| `src/forecasting/analytics/{expansion,adaptive-baseline}/**`, `src/forecasting/cli/**` | полный граф потребителей `history-builder` |
| `package.json` (DDS) | сверка `forecast:*` скриптов |

Файлы darkStore не перечитывались в TASK-002.2: предмет проверки — граф Canonical/Forecasting и
валидаторы DDS; целостность darkStore подтверждена `git status` (§4 отчёта).

### 2.2. Выполненные команды

```bash
# извлечение импортов по проверяемым областям
grep -E "from ['\"]" <файлы анализируемых поддеревьев>

# кто импортирует модуль canonical-dataset (весь репозиторий)
grep -rn 'canonical-dataset' src tests

# валидатор сервера и схема
grep -n 'DECIMAL_UNSIGNED_INTEGER' src/server/sources.ts
grep -rn 'GLOB' src --include=*.sql --include=*.ts
grep -rn 'fractional' src

# числовые утверждения документа (метод указан в самом MIGRATION.md)
find src/forecasting -type f -name '*.ts' | wc -l                  # → 94
find src/forecasting -type f -name '*.ts' | xargs wc -l | tail -1  # → 16875
find src -type f -name '*.ts' | wc -l                              # → 214
find tests -type f -name '*.test.ts' | wc -l                       # → 26
git ls-files 'src/forecasting/**/*.ts' | wc -l                     # → 94

# проверка реальности календарных дат: исполнение настоящей функции DDS
cat > __date-probe.ts <<'TS'
import { isRealCalendarDate } from "./src/server/sources.ts";
for (const c of ["2026-02-28","2026-02-30","2026-99-99","2024-02-29","2025-02-29"])
  console.log(c, isRealCalendarDate(c));
TS
bun run __date-probe.ts && rm __date-probe.ts

# целостность источников
git -C D:/soft/js/darkStoreBB status --porcelain     # → пусто
git -C D:/soft/bun/stat/dds     status --porcelain   # → ?? docs/ui/audit/ (был до работ)

# автопроверки документов
DSA_DARKSTORE_ROOT=D:/soft/js/darkStoreBB DSA_DDS_ROOT=D:/soft/bun/stat/dds \
  bash scripts/audit-migration-docs.sh               # → PASS WITH WARNINGS, exit 3
bash scripts/tests/test-audit-migration-docs.sh      # → PASS, 10/10, exit 0

# сравнение двух клонов DDS (почему нужна сверка HEAD)
git -C D:/soft/bun/dds diff --stat 099f37b2 HEAD -- src/forecasting src/server
```

Вывод проверки дат (`bun run __date-probe.ts`, реальная функция `src/server/sources.ts:31-36`):

```
2026-02-28 true
2026-02-30 false
2026-99-99 false
2024-02-29 true
2025-02-29 false
```

Временный файл `__date-probe.ts` удалён; `git status` DDS после прогона — только
предсуществовавший `?? docs/ui/audit/`.

---

## 3. Результаты позитивных и негативных тестов

### 3.1. Тесты аудит-скрипта (`scripts/tests/test-audit-migration-docs.sh`)

Изоляция: каждый сценарий — собственный `mktemp -d` с собственными документами и собственными
git-репозиториями-заглушками; рабочие darkStore/DDS не читаются и не изменяются.

| № | Входные условия | Ожидаемый статус | Фактический статус | Exit (ожид./факт) | Результат |
|---|---|---|---|---|---|
| S1 | все документы существуют и ссылки корректны | PASS | PASS | 0 / 0 | OK |
| S2 | отсутствует один из документов (`docs/MIGRATION_AUDIT.md` удалён) | FAIL | FAIL | 1 / 1 | OK |
| S3 | есть битая локальная Markdown-ссылка (`docs/NOT_EXISTS.md`) | FAIL | FAIL | 1 / 1 | OK |
| S4 | есть внешняя HTTPS-ссылка (`https://github.com/goshva/dds`) | PASS | PASS | 0 / 0 | OK |
| S5 | есть planned-путь (`packages/superset-core/src/index.ts`) | PASS WITH WARNINGS | PASS WITH WARNINGS | 3 / 3 | OK |
| S6 | заданы корректные `DSA_DARKSTORE_ROOT` и `DSA_DDS_ROOT` | PASS | PASS | 0 / 0 | OK |
| S7 | задан неверный путь исходного репозитория (существующий каталог, не git) | FAIL | FAIL | 1 / 1 | OK |
| S8 | в документе присутствует Windows-путь | PASS WITH WARNINGS | PASS WITH WARNINGS | 3 / 3 | OK |
| S9 | исходный репозиторий имеет незакоммиченные изменения | FAIL | FAIL | 1 / 1 | OK |
| S10 | отсутствует доступ к исходному репозиторию (переменные не заданы, поиск пуст) | UNVERIFIED | UNVERIFIED | 2 / 2 | OK |

**Итог: 10 пройдено, 0 провалено; exit 0.**

Дефекты, найденные тестами в процессе разработки (исправлены до сдачи — это и есть ценность
негативных сценариев):

1. `grep -o` при нескольких файлах добавляет префикс `имя-файла:` → извлечённые SHA не совпадали с
   HEAD и давали ложный WARN. Исправлено флагом `-h` в `run_grep_o`.
2. `grep -n` использовался для разбора ссылок → номер строки попадал в значение и все ссылки
   выглядели битыми. Разделены `run_grep` (`-n`) и `run_grep_o` (`-oh`).
3. Шаблон самопроверки `[A-Za-z]:[\\/]` ложно срабатывал на `https://`. Добавлена граница
   `(^|[^A-Za-z0-9_])`.

### 3.2. Негативные проверки предметной области

| № | Проверка | Как выполнена | Результат |
|---|---|---|---|
| N1 | дробное значение не должно попасть в опубликованный CSV | чтение `builder.ts:79-86` (`include`, `conditional`) + `sources.ts:161` (`^\d+$`, отказ) | зафиксирован запрет публикации; тест внесён в `MIGRATION.md` §10 |
| N2 | отрицательное значение | чтение `builder.ts:75-78`: `continue`/`rejectedRows++` **отсутствуют** → строка остаётся в наборе, сервер её отвергнет | зафиксирован запрет публикации (новое) |
| N4-N8 | даты `2026-02-28` / `2026-02-30` / `2026-99-99` / `2024-02-29` / `2025-02-29` | **исполнение** настоящей `isRealCalendarDate` | `true / false / false / true / false` — совпало с ожиданием |
| — | `GLOB` как календарная валидация | чтение `001_init.sql:68` | формат-only: `2026-02-30` и `2026-99-99` проходят GLOB → GLOB не является календарной проверкой |

### 3.3. Автопроверка самих документов (положительный прогон)

`ИТОГ: PASS WITH WARNINGS (exit 3)` при явно заданных `DSA_DARKSTORE_ROOT` / `DSA_DDS_ROOT`:

| Проверка | Результат |
|---|---|
| 1. Документы существуют | PASS |
| 2. Markdown-ссылки (2 локальные, 0 битых, 0 planned, 0 non-standard) | PASS |
| 3. Внешние URL | PASS (0 найдено) |
| 4. Planned-пути не созданы | PASS |
| 5. Секреты | PASS |
| 6. Переносимость: жёсткие пути в скрипте | PASS |
| 7. Абсолютные Windows-пути в документах (8 строк) | **WARN** |
| 8. Независимость источников (`git status`) | PASS |
| 8b. Совпадение HEAD с базой документа | PASS |
| 9. Структура markdown | PASS |
| 10. Обязательные разделы + DRAFT | PASS |

Предупреждение §7 ожидаемо: `MIGRATION.md` намеренно фиксирует абсолютные пути и коммиты
репозиториев-источников. Отдельно проверен прогон **без** переменных окружения: автоопределение
находит один из двух клонов DDS (`D:/soft/bun/dds`, +13 коммитов) и выдаёт
`ИТОГ: UNVERIFIED (exit 2)` — полноценный PASS не возвращается, что и требуется заданием §5.5.

---

## 4. Ограничения проверки

1. **E3/E4 не существуют.** Extraction Engine и нормализатор raw → `daily_metrics` в репозитории
   отсутствуют; проверены только требования к ним. Интеграционная совместимость не доказана.
2. **Тесты DDS не исполнялись.** `node_modules` в DDS отсутствуют; установка зависимостей не
   входит в задание. Выводы о контрактах сделаны чтением кода и тестовых файлов; статус «тесты
   проходят» в источнике — UNVERIFIED.
3. **`bun test tests/forecasting` не запускался** — по той же причине (нет зависимостей).
4. **Живой Superset не опрашивался** — поведение Extension оценено статически (это граница TASK-002).
5. **Markdown-линтер не устанавливался** (задание §7: не ставить лишние зависимости). Структура
   проверена самописными проверками: сбалансированность fenced-блоков, разрешение ссылок, наличие
   обязательных разделов.
6. **Regex-разборщик ссылок ограничен** (вложенные скобки, `)` в title, reference-ссылки, autolink,
   HTML `<a>`, экранирование `\)`) — ограничения напечатаны скриптом и описаны в его шапке. В
   текущих документах такие конструкции не используются.
7. **`isRealCalendarDate` для годов < 100** не покрыта сценариями N4-N8; граница разбора не
   проверялась.
8. **Два клона DDS.** Базой документа выбран `D:/soft/bun/stat/dds` @ `099f37b2`. Второй клон
   (`D:/soft/bun/dds`, +13 коммитов) отличается только `src/server/{routes.ts,forecast-evaluation.ts,
   services/forecasting-read-models.ts}` (проверено `git diff --stat`) и на выводы не влияет; скрипт
   теперь предупреждает при несовпадении HEAD с документированным SHA.
9. **Экспорт в CSV проверялся чтением, а не запуском** `writeStage32Artifacts` (нет зависимостей DDS).
10. **Правки в `MIGRATION.md` минимальны**: только исправления фактов и необходимые уточнения; ни одно
    архитектурное решение (целевые пути, этапы, риски) не пересматривалось.

---

## 5. Таблица PASS / FAIL / UNVERIFIED

### 5.1. Замечания независимой проверки

| № | Замечание | Статус | Комментарий |
|---|---|---|---|
| 1.1 | Повторная проверка импортов DDS | **PASS** | 5 областей, grep + чтение |
| 1.2 | `MIGRATION_AUDIT.md` не противоречит `MIGRATION.md` | **PASS** | граф и статусы согласованы |
| 1.3 | Code-dependency / data-dependency / направление импортов | **PASS** | `MIGRATION.md` §4.5.2, §6 |
| 1.4 | `history-builder.ts` не переносится автоматически | **PASS** | ответственность по потребителям |
| 2.1 | Разделение четырёх предметов доказательства | **PASS** | E1-E4 |
| 2.2 | Общий статус module-level / unverified integration | **PASS** | зафиксирован дословно |
| 2.3 | Нет утверждения совместимости Extraction Engine | **PASS** | запрет + критерий готовности E4 |
| 2.4 | Структура входа нормализатора и provenance | **PASS** | §4.5.3.7, без новых полей |
| 3.1 | Требование целых неотрицательных на сервере | **PASS** | `sources.ts:105,161` |
| 3.2 | Запрет публикации при `fractional_value` | **PASS** | §4.5.3.3 |
| 3.3 | `conditional` не является разрешением | **PASS** | §4.5.3.3 |
| 3.4 | Негативный тест N1 | **PASS** | §10 |
| 3.5 | Алгоритм Canonical Builder не менялся | **PASS** | `git diff` источников пуст |
| 4.1 | Разделение формата и календарной даты | **PASS** | §4.5.3.4, §4.5.3.5 |
| 4.2 | Тесты N4-N8 | **PASS** | исполнение функции подтвердило |
| 4.3 | GLOB не считается календарной валидацией | **PASS** | записано явно |
| 5.1-5.7 | Замечания к `audit-migration-docs.sh` | **PASS** | все 7 + 1 дополнительное |
| 6 | 10 сценариев тестирования скрипта | **PASS** | 10/10 |
| 7 | Ограничения (не менять источники/алгоритмы/DRAFT) | **PASS** | см. §5.3 |

### 5.2. Компоненты и контракты

| Объект | Статус | Основание |
|---|---|---|
| Схема canonical CSV ↔ `CANONICAL_COLUMNS` | **PASS** | литеральная сверка `reports.ts:274-282` ↔ `sources.ts:28` |
| Схема `daily_metrics` (DDL) | **PASS** | `001_init.sql:65-91` |
| Модульная совместимость Canonical ↔ `daily_metrics` | **PASS** | E1+E2 |
| Целочисленность/неотрицательность значений | **FAIL при нарушении** | builder пропускает; сервер отвергает → публикация запрещена |
| Реальность календарной даты на входе | **UNVERIFIED** | в `daily_metrics` только GLOB |
| «rows не потеряны» (`points.length === lines.length-1`) | **UNVERIFIED** | интеграционный тест не предъявлен |
| Extraction Engine (E3) | **NOT IMPLEMENTED** | кода нет |
| Adapter/normalizer raw → `daily_metrics` (E4) | **UNVERIFIED (SPEC ONLY)** | только требования |
| Совместимость Extraction Engine с Canonical | **UNVERIFIED** | контракт преобразования и интеграционный тест отсутствуют |
| Независимость darkStore/DDS | **PASS** | `git status` пуст (в DDS — предсуществовавший untracked `docs/ui/audit/`) |
| `git diff` исходных репозиториев | **PASS** | пуст |
| Статус DRAFT | **PASS** | сохранён |

### 5.3. Итог по задаче

**PASS** по всем пунктам, которые можно проверить в рамках задания. Оставшиеся **UNVERIFIED**
(E3/E4, интеграционный тест, реальность даты на входе, `rows not lost`) относятся к **будущим**
задачам и не могут быть закрыты документацией — они перечислены в §4 и в `MIGRATION.md` §10 (N9).

---

## 6. Git diff --stat

Статистика коммита с исправлениями (`git show --stat <SHA исправлений>`):

```
 MIGRATION.md                               | 317 ++++++++++++---
 docs/MIGRATION_AUDIT.md                    | 509 ++++++++++++++++-------
 scripts/audit-migration-docs.sh            | 629 ++++++++++++++++++++---------
 scripts/tests/test-audit-migration-docs.sh | 222 ++++++++++
 4 files changed, 1284 insertions(+), 393 deletions(-)
```

Этот отчёт (`docs/TASK-002.2-REPORT.md`, 360 строк) добавлен отдельным коммитом — см. §7.
Его статистика:

```
 docs/TASK-002.2-REPORT.md | 360 ++++++++++++++++++++++++++++++++++++++++++++
 1 file changed, 360 insertions(+)
```

Проверка неизменности источников:

```
git -C D:/soft/js/darkStoreBB status --porcelain   → пусто
git -C D:/soft/bun/stat/dds   status --porcelain   → ?? docs/ui/audit/   (существовал до работ)
```

---

## 7. SHA коммита

| Роль | SHA |
|---|---|
| Проверяемый коммит (объект ревью) | `2c78096f0b70d85c3342c2064bb7a671f74ae501` |
| Коммит с исправлениями TASK-002.2 | `1ae677cc48b0a4d7aa817465be5851103780f428` |
| Предыдущее состояние (ветка до TASK-002.2) | `2c78096` |

Состав коммита `1ae677cc48b0a4d7aa817465be5851103780f428` (проверяется `git show --stat 1ae677c`):
`MIGRATION.md`, `docs/MIGRATION_AUDIT.md`, `scripts/audit-migration-docs.sh`,
`scripts/tests/test-audit-migration-docs.sh` — 4 файла, +1284 / −393.

**О статусе DRAFT.** Документы и решения сохранены в статусе **DRAFT**: изменение статуса
выполняется отдельным решением владельца проекта. Переход к **TASK-003 не выполнялся** —
работа остановлена и ожидает проверки владельца проекта.

**Об ограничении self-reference.** Полный SHA коммита невозможно записать внутрь самого коммита
(хеш зависит от содержимого). Поэтому в таблице приведён SHA коммита с исправлениями
(`1ae677c…`), а этот отчёт добавлен следующим, отдельным коммитом. Точное соответствие
«файлы ↔ SHA» проверяется командой `git show --stat 1ae677c`; для отчёта — `git log --oneline -- docs/TASK-002.2-REPORT.md`.
