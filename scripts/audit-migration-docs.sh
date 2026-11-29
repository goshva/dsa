#!/usr/bin/env bash
# audit-migration-docs.sh — самопроверка документов MIGRATION.md и docs/MIGRATION_AUDIT.md.
#
# Требование TASK-002.1: скрипт обязан работать на Linux/macOS/Git Bash, НЕ содержать
# жёстких абсолютных путей (D:\..., /Users/...), проверять НАСТОЯЩИЕ markdown-ссылки
# ](...), отличать внешние URL от локальных путей, считать planned-пути (ещё не
# существующие цели миграции) отдельно от существующих, выносить итог PASS/FAIL/
# UNVERIFIED/NOT RUN и возвращать ненулевой exit code при провале.
#
# Пути исходных репозиториев НЕ зашиты. Порядок поиска:
#   1. переменные окружения DSA_DARKSTORE_ROOT / DSA_DDS_ROOT (если заданы и валидны);
#   2. автоопределение: поиск рядом с родительской папкой dsa каталогов, чей git remote
#      соответствует ожидаемым GitHub-адресам;
#   3. если ничего не найдено — зависящие от внешнего репо проверки помечаются UNVERIFIED.
#
# Выход: 0 — PASS; 1 — FAIL.

set -u

# ─── расположение ────────────────────────────────────────────────────────────
DSA="$(cd "$(dirname "$0")/.." && pwd)"
MIGRATION="$DSA/MIGRATION.md"
AUDIT="$DSA/docs/MIGRATION_AUDIT.md"
DOCS=("$MIGRATION" "$AUDIT")

# Ожидаемые upstream-адреса внешних репозиториев (для автоопределения пути).
DARKSTORE_REMOTE="darkStoreBB"
DDS_REMOTE="goshva/dds"

FAIL=0
WARN=0
UNVERIFIED=0
NOTRUN=0

# Временные файлы-счётчики для ссылок (создаём один раз, очищаем между секциями)
STAT_OK=$(mktemp); STAT_BROKEN=$(mktemp); STAT_URL=$(mktemp)
STAT_ANCHOR=$(mktemp); STAT_PLANNED=$(mktemp); STAT_URLBAD=$(mktemp)
cleanup() { rm -f "$STAT_OK" "$STAT_BROKEN" "$STAT_URL" "$STAT_ANCHOR" "$STAT_PLANNED" "$STAT_URLBAD"; }
trap cleanup EXIT

# Итоги по секциям: имя=статус
declare -a RESULTS=()
record() { RESULTS+=("$1: $2"); }

# ─── поиск внешнего репозитория по git remote ────────────────────────────────
# $1 = переменная окружения с подсказкой, $2 = подстрока remote, $3 = имя для лога
# Возвращает путь к репозиторию или 1 (не найдено).
# Для ускорения НЕ перебираем все подкаталоги — используем прямой список + env-подсказку.
find_repo() {
  local hint="$1" needle="$2" label="$3" cand
  # 1. явная подсказка
  if [ -n "${hint:-}" ] && git -C "$hint" rev-parse --git-dir >/dev/null 2>&1; then
    echo "$hint"; return 0
  fi
  # 2. известные места (без глубокого рекурсивного поиска)
  for cand in \
    "$DSA/../$label" \
    "$DSA/../../$label" \
    "$DSA/stat/$label" \
    "$DSA/../stat/$label"; do
    [ -d "$cand" ] || continue
    if git -C "$cand" rev-parse --git-dir >/dev/null 2>&1; then
      if git -C "$cand" remote get-url origin 2>/dev/null | grep -q "$needle"; then
        echo "$(cd "$cand" && pwd)"; return 0
      fi
    fi
  done
  return 1
}

echo "=================================================================="
echo " DSA migration docs audit"
echo " workspace: $DSA"
echo " date:      $(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo unknown)"
echo "=================================================================="
echo

# ─── 1. документы существуют (PASS/FAIL) ─────────────────────────────────────
echo "== 1. Документы =="
MISSING=0
for f in "${DOCS[@]}"; do
  if [ -f "$f" ]; then echo "PASS $f"; else echo "FAIL $f отсутствует"; MISSING=1; fi
done
if [ "$MISSING" -eq 0 ]; then record "docs-exist" "PASS"; else record "docs-exist" "FAIL"; FAIL=$((FAIL+1)); fi
echo

# если документов нет — дальнейший анализ бессмыслен
if [ "$MISSING" -eq 1 ]; then
  echo "AUDIT RESULT: FAIL (отсутствуют документы)"
  exit 1
fi

# ─── 2. настоящие markdown-ссылки ](...) ─────────────────────────────────────
echo "== 2. Markdown-ссылки: разрешение локальных целей =="
# Формат ссылки: [текст](путь). Разбираем пофайлово, т.к. относительная цель считается
# от директории конкретного файла.
LINK_TOTAL=0
LINK_BROKEN=0
LINK_URL=0
LINK_ANCHOR=0
LINK_PLANNED=0
while IFS= read -r doc; do
  docdir=$(dirname "$doc")
  # извлекаем цели ](...) из всей строки
  grep -oE '\]\([^)]+\)' "$doc" 2>/dev/null | sed -E 's/^\]\(//; s/\)$//' | while IFS= read -r raw; do
    target="$raw"
    # отбрасываем якорь #... и title "..."
    target="${target%%#*}"
    target="${target%% *}"
    # внешние URL
    case "$target" in
      http://*|https://*|ftp://*|mailto:*)
        echo "URL    $raw"
        echo "$raw" >> "$STAT_URL"
        continue ;;
    esac
    if [ -z "$target" ]; then
      echo "ANCHOR $raw"
      echo "$raw" >> "$STAT_ANCHOR"
      continue
    fi
    # локальный относительный путь: проверяем разрешение от папки документа И от корня dsa
    if [ -e "$docdir/$target" ] || [ -e "$DSA/$target" ]; then
      echo "PASS   $target"
      echo "$target" >> "$STAT_OK"
    else
      # planned-путь целевой архитектуры DSA (ещё не перенесён) — не считаем битым
      case "$target" in
        apps/*|packages/*|configs/*|src/*|tests/*)
          echo "PLANNED $target"
          echo "$target" >> "$STAT_PLANNED"
          ;;
        *)
          echo "FAIL   $target — неразрешённая ссылка в $(basename "$doc")"
          echo "$target" >> "$STAT_BROKEN"
          ;;
      esac
    fi
  done
done <<< "$(printf '%s\n' "${DOCS[@]}")"

# сбор счётчиков из временных файлов
LINK_OK=$(wc -l < "$STAT_OK" 2>/dev/null | tr -d ' ' || echo 0)
LINK_BROKEN=$(wc -l < "$STAT_BROKEN" 2>/dev/null | tr -d ' ' || echo 0)
LINK_URL=$(wc -l < "$STAT_URL" 2>/dev/null | tr -d ' ' || echo 0)
LINK_ANCHOR=$(wc -l < "$STAT_ANCHOR" 2>/dev/null | tr -d ' ' || echo 0)
LINK_PLANNED=$(wc -l < "$STAT_PLANNED" 2>/dev/null | tr -d ' ' || echo 0)
echo "-- итоги ссылок: ok=${LINK_OK:-0} broken=${LINK_BROKEN:-0} url=${LINK_URL:-0} anchor=${LINK_ANCHOR:-0} planned=${LINK_PLANNED:-0}"
if [ "${LINK_BROKEN:-0}" -gt 0 ]; then
  record "md-links" "FAIL"; FAIL=$((FAIL+1))
else
  record "md-links" "PASS"
fi
echo

# ─── 3. external URL не должны выглядеть как локальные пути ──────────────────
echo "== 3. Внешние ссылки =="
URL_BAD=0
grep -oE '\]\([^)]+\)' "${DOCS[@]}" 2>/dev/null | sed -E 's/.*\]\(//; s/\)$//' | while IFS= read -r t; do
  case "$t" in
    http://*|https://*)
      # должен быть корректный scheme + хост
      if ! echo "$t" | grep -qE '^https?://[^/]+\..+'; then
        echo "FAIL   подозрительный URL: $t"
        echo x >> "$STAT_URLBAD"
      else
        echo "PASS   $t"
      fi ;;
  esac
done
URL_BADN=$(wc -l < "$STAT_URLBAD" 2>/dev/null | tr -d ' ' || echo 0)
if [ "${URL_BADN:-0}" -gt 0 ]; then record "external-url" "FAIL"; FAIL=$((FAIL+1)); else record "external-url" "PASS"; fi
echo

# ─── 4. planned-пути НЕ должны существовать (иначе план устарел) ──────────────
echo "== 4. Planned-пути целевой архитектуры =="
PLANNED_EXISTS=0
# типичные planned-цели миграции (из §5 Target Architecture)
for planned in apps/extension packages/superset-core src/catalog src/api src/canonical src/forecasting src/pii configs/vkusvill-prod.json; do
  if [ -e "$DSA/$planned" ]; then
    echo "WARN   planned уже существует: $planned (пересмотреть этап/статус)"
    PLANNED_EXISTS=$((PLANNED_EXISTS+1))
    WARN=$((WARN+1))
  else
    echo "OK     не создан (ожидаемо): $planned"
  fi
done
if [ "$PLANNED_EXISTS" -gt 0 ]; then record "planned-paths" "WARN"; else record "planned-paths" "PASS"; fi
echo

# ─── 5. секреты (отдельная проверка) ─────────────────────────────────────────
echo "== 5. Секреты / чувствительные данные =="
SECRET=0
PATTERNS='csrftoken=[A-Za-z0-9._-]{8,}|Authorization:[[:space:]]*Bearer[[:space:]]+[A-Za-z0-9._-]{8,}|(password|passwd|secret|api[_-]?key)[[:space:]]*[:=][[:space:]]*"[^"$]{6,}"|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----'
if grep -nEi "$PATTERNS" "${DOCS[@]}" 2>/dev/null; then
  echo "FAIL обнаружены строки, похожие на секреты"
  SECRET=1
else
  echo "PASS совпадений нет"
fi
if [ "$SECRET" -gt 0 ]; then record "secrets" "FAIL"; FAIL=$((FAIL+1)); else record "secrets" "PASS"; fi
echo

# ─── 6. жёсткие абсолютные пути в скрипте/документах (кроссплатформенность) ────
echo "== 6. Переносимость: жёсткие пути в СКРИПТЕ =="
# Проверяем, что в теле скрипта (кроме комментариев и строк с 'grep') нет присвоений
# жёстких путей к внешним репозиториям вида DARKSTORE="D:\..." или "/d/soft/js/...".
SELF_HARD=0
if grep -v '^#' "$0" 2>/dev/null | grep -vE '^[[:space:]]*#|grep' | grep -qE '(DARKSTORE|DDS)=[^$]*[A-Z]:\|(/d/soft/(js|bun))'; then
  echo "FAIL скрипт содержит жёсткие пути к внешним репозиториям (используйте env vars)"
  SELF_HARD=1; FAIL=$((FAIL+1))
else
  echo "PASS скрипт не содержит жёстких путей к репозиториям"
fi
if [ "$SELF_HARD" -gt 0 ]; then record "script-portable" "FAIL"; else record "script-portable" "PASS"; fi
echo
echo "-- жёсткие пути в ДОКУМЕНТАХ (только предупреждение — допустимы как ссылки-источники) --"
HARD_DOC=$(grep -nE 'D:\|[A-Z]:\' "${DOCS[@]}" 2>/dev/null | wc -l | tr -d ' ')
if [ "${HARD_DOC:-0}" -gt 0 ]; then
  echo "WARN в документах $HARD_DOC строк с путями вида D:\ (разрешено для указания репозиториев-источников)"
  WARN=$((WARN+1))
else
  echo "OK путей вида D:\ в документах нет"
fi
echo


# ─── 7. неизменность исходных репозиториев ───────────────────────────────────
echo "== 7. Независимость исходных репозиториев (git status) =="
DARKSTORE=$(find_repo "${DSA_DARKSTORE_ROOT:-}" "$DARKSTORE_REMOTE" darkStore) || DARKSTORE=""
DDS=$(find_repo "${DSA_DDS_ROOT:-}" "$DDS_REMOTE" dds) || DDS=""
REPO_STATE=PASS
for pair in "darkStore|$DARKSTORE" "dds|$DDS"; do
  name="${pair%%|*}"; rpath="${pair#*|}"
  if [ -z "$rpath" ]; then
    echo "UNVERIFIED $name: путь не определён (задайте DSA_${name}_ROOT или положите репо рядом)"
    UNVERIFIED=$((UNVERIFIED+1))
    continue
  fi
  # игнорируем известный untracked docs/ui/audit/ (пользовательский, не наш)
  out=$(git -C "$rpath" status --porcelain 2>/dev/null | grep -v '^?? docs/ui/audit/$' || true)
  if [ -z "$out" ]; then
    echo "PASS   $name ($rpath) чист"
  else
    echo "FAIL   $name ($rpath) имеет незакоммиченные изменения:"
    echo "$out" | sed 's/^/         /'
    REPO_STATE=FAIL; FAIL=$((FAIL+1))
  fi
done
if [ "$REPO_STATE" = FAIL ]; then record "source-clean" "FAIL"
elif [ "$UNVERIFIED" -gt 0 ]; then record "source-clean" "UNVERIFIED"
else record "source-clean" "PASS"; fi
echo

# ─── 8. структура markdown: сбалансированные fenced-блоки ────────────────────
echo "== 8. Структура markdown =="
MD_STATE=PASS
for f in "${DOCS[@]}"; do
  fences=$(grep -c '^```' "$f" 2>/dev/null || echo 0)
  if [ $((fences % 2)) -eq 0 ]; then
    echo "PASS   $(basename "$f"): fenced-блоки сбалансированы ($fences)"
  else
    echo "FAIL   $(basename "$f"): нечётное число fenced-маркеров ($fences)"
    MD_STATE=FAIL; FAIL=$((FAIL+1))
  fi
done
if [ "$MD_STATE" = FAIL ]; then record "markdown-structure" "FAIL"; else record "markdown-structure" "PASS"; fi
echo

# ─── 9. обязательные разделы MIGRATION.md (проверка полноты) ──────────────────
echo "== 9. Обязательные разделы =="
SEC_STATE=PASS
for sec in "Migration Decision Matrix" "Dependency Map" "Migration Sequence" "Open Questions"; do
  if grep -q "$sec" "$MIGRATION"; then echo "PASS   раздел: $sec"; else echo "FAIL   нет раздела: $sec"; SEC_STATE=FAIL; FAIL=$((FAIL+1)); fi
done
# статус DRAFT должен присутствовать
if grep -qiE 'DRAFT' "$MIGRATION"; then echo "PASS   есть пометка DRAFT"; else echo "WARN   нет пометки DRAFT о статусе"; SEC_STATE=WARN; WARN=$((WARN+1)); fi
if [ "$SEC_STATE" = FAIL ]; then record "sections" "FAIL"
elif [ "$SEC_STATE" = WARN ]; then record "sections" "WARN"
else record "sections" "PASS"; fi
echo

# ─── сводка ──────────────────────────────────────────────────────────────────
echo "=================================================================="
echo " СВОДКА"
echo "=================================================================="
for r in "${RESULTS[@]}"; do echo "  $r"; done
echo
echo "  всего ошибок (FAIL):        $FAIL"
echo "  предупреждений (WARN):      $WARN"
echo "  непроверено (UNVERIFIED):   $UNVERIFIED"
echo "  не запускалось (NOT RUN):   $NOTRUN"
echo

if [ "$FAIL" -gt 0 ]; then
  echo "AUDIT RESULT: FAIL"
  exit 1
elif [ "$UNVERIFIED" -gt 0 ] || [ "$WARN" -gt 0 ]; then
  echo "AUDIT RESULT: PASS (с предупреждениями/UNVERIFIED — требует внимания)"
  exit 0
else
  echo "AUDIT RESULT: PASS"
  exit 0
fi
