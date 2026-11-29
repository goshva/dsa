#!/usr/bin/env bash
# audit-migration-docs.sh — самопроверка документов MIGRATION.md и docs/MIGRATION_AUDIT.md.
#
# Назначение (TASK-002.2): проверять НАСТОЯЩИЕ markdown-ссылки ](...), отличать внешние URL
# от локальных путей, считать planned-пути (ещё не существующие цели миграции) отдельно от
# существующих, и выносить РАЗДЕЛЬНЫЙ итог: PASS / PASS WITH WARNINGS / UNVERIFIED / FAIL.
#
# ─── Итоговые статусы и exit code ─────────────────────────────────────────────
#   0  PASS                  — все проверки пройдены, предупреждений нет.
#   3  PASS WITH WARNINGS    — блокирующих ошибок нет, но есть предупреждения
#                              (planned-пути, Windows-пути в документах и т. п.).
#   2  UNVERIFIED            — ОБЯЗАТЕЛЬНУЮ проверку выполнить не удалось (нет доступа к
#                              исходному репозиторию, ошибка grep/awk и т. п.). Полноценный
#                              PASS в этом случае НЕ возвращается.
#   1  FAIL                  — хотя бы одна проверка провалена.
# Только 0 и 3 считаются «зелёными»; 2 и 1 требуют действия.
#
# ─── Переменные окружения (все необязательные) ────────────────────────────────
#   DSA_AUDIT_ROOT              корень аудируемого дерева документов
#                               (по умолчанию — родительская папка самого скрипта).
#   DSA_DARKSTORE_ROOT          явный путь к клону darkStore (git remote darkStoreBB).
#   DSA_DDS_ROOT                явный путь к клону DDS (git remote goshva/dds).
#   DSA_SOURCE_SEARCH_ROOT      каталог для автоопределения исходных репозиториев
#                               (по умолчанию — родительская папка DSA_AUDIT_ROOT).
#   DSA_SOURCE_SEARCH_DEPTH     глубина автоопределения (по умолчанию 2).
#
# Жёсткие абсолютные пути к рабочим каталогам в скрипте ОТСУТСТВУЮТ: всё берётся из
# переменных окружения либо вычисляется от расположения скрипта.
#
# Семантика путей исходных репозиториев:
#   * переменная НЕ задана            → автоопределение; не найдено ⇒ UNVERIFIED;
#   * переменная задана, путь валиден → используются эти репозитории;
#   * переменная задана, путь невалиден (нет каталога / не git-репозиторий /
#     не совпал remote)               ⇒ FAIL (явная конфигурация неверна).
#
# ─── ОГРАНИЧЕНИЯ ВСТРОЕННОГО РАЗБОРЩИКА MARKDOWN-ССЫЛОК ───────────────────────
# Разбор выполняется регулярным выражением grep -oE '\]\([^)]+\)'. Это НЕ полноценный
# markdown-парсер. Он НЕ поддерживает и потому НЕ проверяет:
#   1) ссылки с вложенными скобками в URL/пути — `[t](a(b).md)`: совпадение обрывается
#      на первой `)`, хвост остаётся мусором (такая ссылка почти наверняка даст FAIL);
#   2) ссылки с title, содержащим `)` — `[t](path "ti)tle")`;
#   3) reference-ссылки `[t][id]` и их определения `[id]: path` — не проверяются вовсе;
#   4) autolink `<https://...>` и HTML-ссылки `<a href="...">` — не проверяются;
#   5) несколько ссылок в одной строке обрабатываются, но смежные `](`...`)` без
#      разделителя могут склеиться;
#   6) экранирование `\)` внутри цели не распознаётся.
# Перечисленные конструкции в текущих документах не используются. Если они появятся,
# скрипт может дать ложный FAIL/пропуск — это осознанная граница проверки, а не гарантия.
# Разрешение локальных путей: сначала относительно каталога самого документа (стандартная
# семантика markdown), затем — как fallback — относительно корня DSA_AUDIT_ROOT; попадание
# только во fallback помечается как non-standard (WARN), чтобы не маскировать ошибку.
#
# Совместимость: Linux / macOS / Git Bash (bash 3.2+; без ассоциативных массивов,
# без mapfile, без GNU-специфичных ключей grep).

set -u

# ─── расположение ────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DSA_ROOT="${DSA_AUDIT_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"

MIGRATION="$DSA_ROOT/MIGRATION.md"
AUDIT="$DSA_ROOT/docs/MIGRATION_AUDIT.md"
DOCS=("$MIGRATION" "$AUDIT")

# Ожидаемые upstream-адреса внешних репозиториев (подстроки git remote origin).
DARKSTORE_REMOTE="darkStoreBB"
DDS_REMOTE="goshva/dds"

SEARCH_ROOT="${DSA_SOURCE_SEARCH_ROOT:-$(cd "$DSA_ROOT/.." 2>/dev/null && pwd || printf '%s' "$DSA_ROOT/..")}"
SEARCH_DEPTH="${DSA_SOURCE_SEARCH_DEPTH:-2}"

# Раздельные счётчики: FAIL / WARN / UNVERIFIED (только обязательные) / NOT RUN
FAIL=0
WARN=0
UNVERIFIED=0
NOTRUN=0

RESULTS=()
record() { RESULTS+=("$1: $2"); }

# ─── безопасный запуск grep без подавления ошибок ─────────────────────────────
# GREP_RC: 0 — совпадения есть, 1 — совпадений нет, >1 — ошибка grep.
# Результат НЕ передаётся в wc напрямую: код возврата grep сохраняется до любого подсчёта.
GREP_OUT=""
GREP_RC=0
run_grep() { # $1 — шаблон ERE, далее — файлы; с номерами строк
  local pattern="$1"; shift
  GREP_OUT="$(grep -nE -- "$pattern" "$@" 2>/dev/null)"
  GREP_RC=$?
  return 0
}

# Извлечение ТОЛЬКО совпадений (grep -oE): нужен для разбора ссылок и SHA, где префикс
# "имя-файла:" или номер строки стали бы частью значения. -h подавляет префикс имени файла
# (иначе при передаче нескольких файлов grep сам добавил бы "file:" к каждому совпадению).
# Код возврата также сохраняется.
run_grep_o() { # $1 — шаблон ERE, далее — файлы
  local pattern="$1"; shift
  GREP_OUT="$(grep -ohE -- "$pattern" "$@" 2>/dev/null)"
  GREP_RC=$?
  return 0
}

# Подсчёт непустых строк без внешних утилит (wc не участвует — нечего подавлять).
count_nonempty_lines() {
  local n=0 line
  while IFS= read -r line; do
    [ -n "$line" ] && n=$((n + 1))
  done
  printf '%s' "$n"
}
count_text_lines() { # $1 — многострочный текст
  if [ -z "${1:-}" ]; then printf '0'; return 0; fi
  printf '%s\n' "$1" | count_nonempty_lines
}

# Ошибка grep/awk в обязательной проверке ⇒ UNVERIFIED, а не молчаливый PASS.
mark_grep_failure() { # $1 — имя проверки, $2 — код возврата
  echo "UNVERIFIED $1: инструмент вернул код $2 (ошибка grep, а не отсутствие совпадений)"
  UNVERIFIED=$((UNVERIFIED + 1))
}

# ─── поиск внешнего репозитория ──────────────────────────────────────────────
# $1 — значение переменной окружения (может быть пустым), $2 — подстрока remote, $3 — имя.
# Печатает "<resolved-path>" и возвращает 0; либо печатает "MISSING"/"INVALID"...
# Используем глобальные переменные, чтобы не терять причину в $( ).
#   FIND_STATUS: ok | unset | invalid | missing
#   FIND_PATH:   путь при ok
find_repo() {
  local hint="$1" needle="$2" label="$3" cand depth
  FIND_STATUS="unset"; FIND_PATH=""

  if [ -n "$hint" ]; then
    if [ ! -d "$hint" ]; then
      FIND_STATUS="missing"; return 0
    fi
    if ! git -C "$hint" rev-parse --git-dir >/dev/null 2>&1; then
      FIND_STATUS="invalid"; return 0
    fi
    local url
    url="$(git -C "$hint" remote get-url origin 2>/dev/null)" || url=""
    case "$url" in
      *"$needle"*) FIND_STATUS="ok"; FIND_PATH="$(cd "$hint" && pwd)"; return 0 ;;
      *) FIND_STATUS="invalid"; return 0 ;;
    esac
  fi

  # автоопределение: прямой список кандидатов, затем ограниченный обход SEARCH_ROOT
  local candidates="$SEARCH_ROOT/$label
$SEARCH_ROOT/stat/$label
$SEARCH_ROOT/../$label
$SEARCH_ROOT/../stat/$label"
  local found=""
  while IFS= read -r cand; do
    [ -n "$cand" ] || continue
    [ -d "$cand" ] || continue
    git -C "$cand" rev-parse --git-dir >/dev/null 2>&1 || continue
    local curl
    curl="$(git -C "$cand" remote get-url origin 2>/dev/null)" || curl=""
    case "$curl" in
      *"$needle"*) found="$cand"; break ;;
    esac
  done <<< "$candidates"

  if [ -z "$found" ] && [ -d "$SEARCH_ROOT" ]; then
    # ограниченный обход: не более SEARCH_DEPTH уровней, без захода в .git
    local listing
    listing="$(find "$SEARCH_ROOT" -maxdepth "$SEARCH_DEPTH" -type d -name .git -prune -print 2>/dev/null)" || listing=""
    local gitdir repo
    while IFS= read -r gitdir; do
      [ -n "$gitdir" ] || continue
      repo="$(dirname "$gitdir")"
      local rurl
      rurl="$(git -C "$repo" remote get-url origin 2>/dev/null)" || rurl=""
      case "$rurl" in
        *"$needle"*) found="$repo"; break ;;
      esac
    done <<< "$listing"
  fi

  if [ -n "$found" ]; then FIND_STATUS="ok"; FIND_PATH="$(cd "$found" && pwd)"; fi
  return 0
}

# ─── ограничения разборщика (печатаются в отчёт) ─────────────────────────────
print_parser_limitations() {
  cat <<'LIMITS'
   Ограничения разборщика ссылок (regex, не markdown-парсер):
     - вложенные скобки в цели `[t](a(b).md)` не поддерживаются;
     - title, содержащий ')' , не поддерживается;
     - reference-ссылки `[t][id]` / `[id]: path` не проверяются;
     - autolink <https://...> и HTML <a href> не проверяются;
     - экранирование '\)' в цели не распознаётся.
LIMITS
}

echo "=================================================================="
echo " DSA migration docs audit"
echo " audit root:  $DSA_ROOT"
echo " search root: $SEARCH_ROOT (depth $SEARCH_DEPTH)"
echo " date:        $(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo unknown)"
echo "=================================================================="
echo
print_parser_limitations
echo

# ─── 1. документы существуют (ОБЯЗАТЕЛЬНО) ───────────────────────────────────
echo "== 1. Документы =="
MISSING=0
for f in "${DOCS[@]}"; do
  if [ -f "$f" ]; then
    echo "PASS $f"
  else
    echo "FAIL $f отсутствует"
    MISSING=1
  fi
done
if [ "$MISSING" -eq 0 ]; then record "docs-exist" "PASS"; else record "docs-exist" "FAIL"; FAIL=$((FAIL + 1)); fi
echo

if [ "$MISSING" -eq 1 ]; then
  echo "ИТОГ: FAIL (отсутствуют документы — дальнейший анализ невозможен)"
  exit 1
fi

# ─── 2. настоящие markdown-ссылки ](...) (ОБЯЗАТЕЛЬНО) ───────────────────────
echo "== 2. Markdown-ссылки: разрешение локальных целей =="
LINK_OK=0
LINK_BROKEN=0
LINK_URL=0
LINK_ANCHOR=0
LINK_PLANNED=0
LINK_NONSTD=0
LINK_GREP_ERRORS=0

for doc in "${DOCS[@]}"; do
  docdir="$(dirname "$doc")"
  run_grep_o '\]\([^)]+\)' "$doc"
  if [ "$GREP_RC" -gt 1 ]; then
    LINK_GREP_ERRORS=$((LINK_GREP_ERRORS + 1))
    echo "UNVERIFIED $(basename "$doc"): grep вернул код $GREP_RC"
    continue
  fi
  raw_list="$GREP_OUT"
  while IFS= read -r raw; do
    [ -n "$raw" ] || continue
    target="$raw"
    target="${target#]\(}"
    target="${target%\)}"
    # <dest> форма
    case "$target" in
      '<'*'>'*) target="${target#<}"; target="${target%%>*}" ;;
      *) target="${target%%[[:space:]]*}" ;;
    esac
    # отбрасываем фрагмент #...
    case "$target" in
      *'#'*) fragment="${target#*#}"; target="${target%%#*}" ;;
      *) fragment="" ;;
    esac
    # внешние схемы URL
    case "$target" in
      [a-zA-Z][a-zA-Z0-9+.-]*://*|mailto:*|tel:*|data:*)
        echo "URL    $target"
        LINK_URL=$((LINK_URL + 1)); continue ;;
    esac
    if [ -z "$target" ]; then
      echo "ANCHOR #${fragment:-}"
      LINK_ANCHOR=$((LINK_ANCHOR + 1)); continue
    fi
    case "$target" in
      /*) primary="$DSA_ROOT$target" ;;
      *)  primary="$docdir/$target" ;;
    esac
    if [ -e "$primary" ]; then
      echo "PASS   $target"
      LINK_OK=$((LINK_OK + 1)); continue
    fi
    if [ "$target" != "${target#/}" ]; then
      : # абсолютный путь уже проверен как root-relative, fallback не применяется
    elif [ -e "$DSA_ROOT/$target" ]; then
      echo "WARN   $target — разрешается только от корня аудита (нестандартная семантика) в $(basename "$doc")"
      LINK_NONSTD=$((LINK_NONSTD + 1)); continue
    fi
    # planned-путь целевой архитектуры DSA (ещё не перенесён) — не считаем битым
    case "$target" in
      apps/*|packages/*|configs/*|src/*|tests/*)
        echo "PLANNED $target"
        LINK_PLANNED=$((LINK_PLANNED + 1)) ;;
      *)
        echo "FAIL   $target — неразрешённая ссылка в $(basename "$doc")"
        LINK_BROKEN=$((LINK_BROKEN + 1)) ;;
    esac
  done <<< "$raw_list"
done

echo "-- итоги ссылок: ok=$LINK_OK broken=$LINK_BROKEN url=$LINK_URL anchor=$LINK_ANCHOR planned=$LINK_PLANNED nonstandard=$LINK_NONSTD"
if [ "$LINK_GREP_ERRORS" -gt 0 ]; then
  record "md-links" "UNVERIFIED"; UNVERIFIED=$((UNVERIFIED + 1))
elif [ "$LINK_BROKEN" -gt 0 ]; then
  record "md-links" "FAIL"; FAIL=$((FAIL + 1))
elif [ "$LINK_PLANNED" -gt 0 ] || [ "$LINK_NONSTD" -gt 0 ]; then
  record "md-links" "WARN"; WARN=$((WARN + 1))
else
  record "md-links" "PASS"
fi
echo

# ─── 3. корректность внешних URL (ОБЯЗАТЕЛЬНО) ───────────────────────────────
echo "== 3. Внешние URL =="
URL_TOTAL=0
URL_BAD=0
for doc in "${DOCS[@]}"; do
  run_grep_o '\]\([^)]+\)' "$doc"
  if [ "$GREP_RC" -gt 1 ]; then mark_grep_failure "external-url" "$GREP_RC"; continue; fi
  url_list="$GREP_OUT"
  while IFS= read -r raw; do
    [ -n "$raw" ] || continue
    t="$raw"; t="${t#]\(}"; t="${t%\)}"; t="${t%%[[:space:]]*}"
    case "$t" in
      http://*|https://*|ftp://*)
        URL_TOTAL=$((URL_TOTAL + 1))
        # схема + непустой хост; host допускает localhost, IP и IPv6-литерал
        if printf '%s' "$t" | grep -qE '^(https?|ftp)://(\[[0-9A-Fa-f:]+\]|[^/?#[:space:]]+)([/?#].*)?$'; then
          echo "PASS   $t"
        else
          echo "FAIL   некорректный URL: $t"
          URL_BAD=$((URL_BAD + 1))
        fi ;;
    esac
  done <<< "$url_list"
done
echo "-- внешних URL: $URL_TOTAL, некорректных: $URL_BAD"
if [ "$URL_BAD" -gt 0 ]; then record "external-url" "FAIL"; FAIL=$((FAIL + 1)); else record "external-url" "PASS"; fi
echo

# ─── 4. planned-пути НЕ должны существовать (WARN) ───────────────────────────
echo "== 4. Planned-пути целевой архитектуры =="
PLANNED_EXISTS=0
for planned in apps/extension packages/superset-core src/catalog src/api src/canonical src/forecasting src/pii configs/vkusvill-prod.json; do
  if [ -e "$DSA_ROOT/$planned" ]; then
    echo "WARN   planned уже существует: $planned (пересмотреть этап/статус)"
    PLANNED_EXISTS=$((PLANNED_EXISTS + 1))
  else
    echo "OK     не создан (ожидаемо): $planned"
  fi
done
if [ "$PLANNED_EXISTS" -gt 0 ]; then record "planned-paths" "WARN"; WARN=$((WARN + 1)); else record "planned-paths" "PASS"; fi
echo

# ─── 5. секреты (ОБЯЗАТЕЛЬНО) ────────────────────────────────────────────────
echo "== 5. Секреты / чувствительные данные =="
PATTERNS='csrftoken=[A-Za-z0-9._-]{8,}|Authorization:[[:space:]]*Bearer[[:space:]]+[A-Za-z0-9._-]{8,}|(password|passwd|secret|api[_-]?key)[[:space:]]*[:=][[:space:]]*"[^"$]{6,}"|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----'
run_grep "$PATTERNS" "${DOCS[@]}"
if [ "$GREP_RC" -gt 1 ]; then
  mark_grep_failure "secrets" "$GREP_RC"
  record "secrets" "UNVERIFIED"
else
  if [ "$GREP_RC" -eq 0 ]; then
    echo "$GREP_OUT"
    echo "FAIL обнаружены строки, похожие на секреты"
    record "secrets" "FAIL"; FAIL=$((FAIL + 1))
  else
    echo "PASS совпадений нет"
    record "secrets" "PASS"
  fi
fi
echo

# ─── 6. переносимость: жёсткие пути в САМОМ скрипте (ОБЯЗАТЕЛЬНО) ────────────
echo "== 6. Переносимость: жёсткие пути в СКРИПТЕ =="
# >>> AUDIT-PATTERN-REGION-BEGIN
# Всё до парного маркера исключается из самопроверки: иначе шаблоны нашли бы сами себя.
SELF_AWK='
  /AUDIT-PATTERN-REGION-BEGIN/ { skip = 1; next }
  /AUDIT-PATTERN-REGION-END/   { skip = 0; next }
  skip { next }
  /^[[:space:]]*#/ { next }
  /(^|[^A-Za-z0-9_])[A-Za-z]:[\\\/]/ { print FNR ": " $0; next }
  /(\/mnt|\/Users|\/home)\// { print FNR ": " $0 }
'
# <<< AUDIT-PATTERN-REGION-END
SELF_HITS="$(awk "$SELF_AWK" "$0" 2>/dev/null)"; SELF_RC=$?
if [ "$SELF_RC" -gt 1 ]; then
  mark_grep_failure "script-portable" "$SELF_RC"
  record "script-portable" "UNVERIFIED"
elif [ -n "$SELF_HITS" ]; then
  echo "$SELF_HITS"
  echo "FAIL скрипт содержит жёсткие пути к рабочим каталогам (используйте переменные окружения)"
  record "script-portable" "FAIL"; FAIL=$((FAIL + 1))
else
  echo "PASS скрипт не содержит жёстких путей к рабочим каталогам"
  record "script-portable" "PASS"
fi
echo

# ─── 7. Windows-пути в ДОКУМЕНТАХ (WARN) ─────────────────────────────────────
echo "== 7. Абсолютные Windows-пути в документах =="
# Код возврата grep сохраняется ДО подсчёта; wc к выводу grep не применяется.
run_grep '[A-Za-z]:\\' "${DOCS[@]}"
if [ "$GREP_RC" -gt 1 ]; then
  mark_grep_failure "windows-paths-in-docs" "$GREP_RC"
  record "windows-paths-in-docs" "UNVERIFIED"
else
  HARD_DOC="$(count_text_lines "$GREP_OUT")"
  if [ "$HARD_DOC" -gt 0 ]; then
    printf '%s\n' "$GREP_OUT" | sed 's/^/       /'
    echo "WARN в документах $HARD_DOC строк с абсолютными Windows-путями (буква диска + двоеточие + обратный слэш;"
    echo "     допустимо для ссылок на репозитории-источники, но не для рабочих каталогов)"
    record "windows-paths-in-docs" "WARN"; WARN=$((WARN + 1))
  else
    echo "OK абсолютных Windows-путей в документах нет"
    record "windows-paths-in-docs" "PASS"
  fi
fi
echo

# ─── 8. неизменность исходных репозиториев (ОБЯЗАТЕЛЬНО) ─────────────────────
echo "== 8. Независимость исходных репозиториев (git status) =="
SRC_STATE="PASS"

check_source_repo() { # $1 — человекочитаемое имя, $2 — значение env, $3 — подстрока remote, $4 — имя каталога
  local name="$1" hint="$2" needle="$3" label="$4" rpath out
  find_repo "$hint" "$needle" "$label"
  case "$FIND_STATUS" in
    missing)
      echo "FAIL   $name: путь из переменной окружения не существует: $hint"
      SRC_STATE="FAIL"; FAIL=$((FAIL + 1)); return 0 ;;
    invalid)
      echo "FAIL   $name: путь из переменной окружения не является ожидаемым git-репозиторием ($needle): $hint"
      SRC_STATE="FAIL"; FAIL=$((FAIL + 1)); return 0 ;;
    unset)
      echo "UNVERIFIED $name: репозиторий не найден; задайте DSA_${name}_ROOT или положите клон в $SEARCH_ROOT"
      UNVERIFIED=$((UNVERIFIED + 1))
      [ "$SRC_STATE" = "PASS" ] && SRC_STATE="UNVERIFIED"
      return 0 ;;
  esac
  rpath="$FIND_PATH"
  case "$name" in
    DARKSTORE) RESOLVED_DARKSTORE="$rpath" ;;
    DDS) RESOLVED_DDS="$rpath" ;;
  esac
  if ! out="$(git -C "$rpath" status --porcelain 2>/dev/null)"; then
    echo "UNVERIFIED $name ($rpath): git status недоступен"
    UNVERIFIED=$((UNVERIFIED + 1))
    [ "$SRC_STATE" = "PASS" ] && SRC_STATE="UNVERIFIED"
    return 0
  fi
  # известный пользовательский untracked-каталог аудита UI не относится к нашим правкам
  out="$(printf '%s\n' "$out" | grep -v '^?? docs/ui/audit/$' || true)"
  if [ -z "$out" ]; then
    echo "PASS   $name ($rpath) чист [HEAD $(git -C "$rpath" rev-parse --short HEAD 2>/dev/null || echo '?')]"
  else
    echo "FAIL   $name ($rpath) имеет незакоммиченные изменения:"
    printf '%s\n' "$out" | sed 's/^/         /'
    SRC_STATE="FAIL"; FAIL=$((FAIL + 1))
  fi
  return 0
}

check_source_repo "DARKSTORE" "${DSA_DARKSTORE_ROOT:-}" "$DARKSTORE_REMOTE" "darkStore"
check_source_repo "DDS" "${DSA_DDS_ROOT:-}" "$DDS_REMOTE" "dds"

# Сверка HEAD найденных репозиториев с базой, зафиксированной в документах.
# Защищает от ситуации «автоопределение нашло другой клон того же репозитория».
RESOLVED_DARKSTORE="${RESOLVED_DARKSTORE:-}"
RESOLVED_DDS="${RESOLVED_DDS:-}"
run_grep_o '[0-9a-f]{40}' "${DOCS[@]}"
if [ "$GREP_RC" -gt 1 ]; then
  mark_grep_failure "source-baseline" "$GREP_RC"
  record "source-baseline" "UNVERIFIED"
else
  DOC_SHAS="$GREP_OUT"
  BASELINE_STATE="PASS"
  for pair in "DARKSTORE|$RESOLVED_DARKSTORE" "DDS|$RESOLVED_DDS"; do
    bname="${pair%%|*}"; bpath="${pair#*|}"
    [ -n "$bpath" ] || continue
    bhead="$(git -C "$bpath" rev-parse HEAD 2>/dev/null)" || bhead=""
    [ -n "$bhead" ] || continue
    if [ -n "$DOC_SHAS" ] && printf '%s\n' "$DOC_SHAS" | grep -qx "$bhead"; then
      echo "PASS   $bname ($bpath) HEAD $bhead совпадает с базой из документов"
    else
      echo "WARN   $bname ($bpath) HEAD $bhead НЕ совпадает ни с одним SHA, зафиксированным в документах"
      BASELINE_STATE="WARN"
    fi
  done
  if [ "$BASELINE_STATE" = "WARN" ]; then record "source-baseline" "WARN"; WARN=$((WARN + 1))
  else record "source-baseline" "PASS"; fi
fi
echo

if [ "$SRC_STATE" = "FAIL" ]; then record "source-clean" "FAIL"
elif [ "$SRC_STATE" = "UNVERIFIED" ]; then record "source-clean" "UNVERIFIED"
else record "source-clean" "PASS"; fi
echo

# ─── 9. структура markdown (ОБЯЗАТЕЛЬНО) ─────────────────────────────────────
echo "== 9. Структура markdown =="
MD_STATE="PASS"
for f in "${DOCS[@]}"; do
  run_grep '^```' "$f"
  if [ "$GREP_RC" -gt 1 ]; then
    mark_grep_failure "markdown-structure" "$GREP_RC"
    MD_STATE="UNVERIFIED"; continue
  fi
  fences="$(count_text_lines "$GREP_OUT")"
  if [ $((fences % 2)) -eq 0 ]; then
    echo "PASS   $(basename "$f"): fenced-блоки сбалансированы ($fences)"
  else
    echo "FAIL   $(basename "$f"): нечётное число fenced-маркеров ($fences)"
    MD_STATE="FAIL"; FAIL=$((FAIL + 1))
  fi
done
if [ "$MD_STATE" = "FAIL" ]; then record "markdown-structure" "FAIL"
elif [ "$MD_STATE" = "UNVERIFIED" ]; then record "markdown-structure" "UNVERIFIED"
else record "markdown-structure" "PASS"; fi
echo

# ─── 10. обязательные разделы (ОБЯЗАТЕЛЬНО) ──────────────────────────────────
echo "== 10. Обязательные разделы =="
SEC_STATE="PASS"
for sec in "Migration Decision Matrix" "Dependency Map" "Migration Sequence" "Open Questions"; do
  run_grep "$sec" "$MIGRATION"
  if [ "$GREP_RC" -gt 1 ]; then
    mark_grep_failure "sections" "$GREP_RC"; SEC_STATE="UNVERIFIED"; continue
  fi
  if [ "$GREP_RC" -eq 0 ]; then
    echo "PASS   раздел: $sec"
  else
    echo "FAIL   нет раздела: $sec"
    SEC_STATE="FAIL"; FAIL=$((FAIL + 1))
  fi
done
run_grep 'DRAFT' "$MIGRATION"
if [ "$GREP_RC" -gt 1 ]; then
  mark_grep_failure "sections" "$GREP_RC"; SEC_STATE="UNVERIFIED"
elif [ "$GREP_RC" -eq 0 ]; then
  echo "PASS   есть пометка DRAFT"
else
  echo "WARN   нет пометки DRAFT о статусе"
  [ "$SEC_STATE" = "PASS" ] && SEC_STATE="WARN"
fi
if [ "$SEC_STATE" = "FAIL" ]; then record "sections" "FAIL"
elif [ "$SEC_STATE" = "UNVERIFIED" ]; then record "sections" "UNVERIFIED"
elif [ "$SEC_STATE" = "WARN" ]; then record "sections" "WARN"; WARN=$((WARN + 1))
else record "sections" "PASS"; fi
echo

# ─── сводка и итоговый статус ────────────────────────────────────────────────
echo "=================================================================="
echo " СВОДКА"
echo "=================================================================="
for r in ${RESULTS[@]+"${RESULTS[@]}"}; do echo "  $r"; done
echo
echo "  всего ошибок (FAIL):        $FAIL"
echo "  предупреждений (WARN):      $WARN"
echo "  непроверено (UNVERIFIED):   $UNVERIFIED"
echo "  не запускалось (NOT RUN):   $NOTRUN"
echo

if [ "$FAIL" -gt 0 ]; then
  echo "ИТОГ: FAIL"
  exit 1
elif [ "$UNVERIFIED" -gt 0 ]; then
  echo "ИТОГ: UNVERIFIED (обязательные проверки не выполнены — полноценный PASS не выдаётся)"
  exit 2
elif [ "$WARN" -gt 0 ]; then
  echo "ИТОГ: PASS WITH WARNINGS"
  exit 3
else
  echo "ИТОГ: PASS"
  exit 0
fi
