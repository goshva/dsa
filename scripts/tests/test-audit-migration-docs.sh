#!/usr/bin/env bash
# test-audit-migration-docs.sh — проверки scripts/audit-migration-docs.sh (TASK-002.2, §6).
#
# Каждый сценарий выполняется в ИЗОЛИРОВАННОМ временном каталоге: создаются собственные
# копии документов и собственные git-репозитории-заглушки. Рабочие репозитории darkStore и
# DDS НЕ читаются и НЕ изменяются (кроме случая явной передачи пути — он тоже берётся в
# временном каталоге).
#
# Сторонние зависимости не используются: только bash + git (git нужен и самому аудиту).
#
# Для каждого сценария фиксируются: входные условия, ожидаемый статус, фактический статус
# и exit code. Любое расхождение ожидания и факта делает прогон провальным (exit 1).
#
# Использование: bash scripts/tests/test-audit-migration-docs.sh

set -u

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS_DIR="$(cd "$TESTS_DIR/.." && pwd)"
AUDIT_SCRIPT="$SCRIPTS_DIR/audit-migration-docs.sh"

if [ ! -f "$AUDIT_SCRIPT" ]; then
  echo "FAIL: не найден проверяемый скрипт: $AUDIT_SCRIPT" >&2
  exit 1
fi
if ! command -v git >/dev/null 2>&1; then
  echo "FAIL: git не найден в PATH (нужен для сценариев с исходными репозиториями)" >&2
  exit 1
fi

TMPROOT="$(mktemp -d)"
cleanup() { [ -n "${TMPROOT:-}" ] && rm -rf "$TMPROOT"; }
trap cleanup EXIT

PASSED=0
FAILED=0

# ─── вспомогательные функции ─────────────────────────────────────────────────

# make_repo <path> <remote-url> → печатает SHA HEAD
make_repo() {
  local p="$1" remote="$2"
  mkdir -p "$p"
  git -C "$p" init -q >/dev/null 2>&1
  git -C "$p" remote add origin "$remote" >/dev/null 2>&1 || git -C "$p" remote set-url origin "$remote"
  printf 'fixture\n' > "$p/file.txt"
  git -C "$p" add -A >/dev/null 2>&1
  git -C "$p" -c user.email=test@example.invalid -c user.name=TestFixture commit -q -m init >/dev/null 2>&1
  git -C "$p" rev-parse HEAD
}

# make_docs_root <dir> <sha-darkstore> <sha-dds>
make_docs_root() {
  local root="$1" sha_ds="$2" sha_dds="$3"
  mkdir -p "$root/docs"
  cat > "$root/MIGRATION.md" <<EOF
# Fixture MIGRATION.md

**Статус: DRAFT — фикстура для тестов аудит-скрипта.**

## Migration Decision Matrix
| Компонент | Решение |

## Dependency Map
Связи описаны здесь.

## Migration Sequence
Этапы описаны здесь.

## Open Questions
Открытые вопросы описаны здесь.

Зафиксированные базы: darkStore \`$sha_ds\`, DDS \`$sha_dds\`.

Ссылка на аудит: [docs/MIGRATION_AUDIT.md](docs/MIGRATION_AUDIT.md)
EOF
  cat > "$root/docs/MIGRATION_AUDIT.md" <<'EOF'
# Fixture MIGRATION_AUDIT.md

Обратная ссылка: [MIGRATION.md](../MIGRATION.md)
EOF
}

# run_audit <audit-root> <darkstore-env> <dds-env> <search-root> <depth>
#   <darkstore-env>/<dds-env>: "" → переменная не задана (автоопределение)
# Устанавливает глобальные AUDIT_OUT и AUDIT_RC.
run_audit() {
  local aroot="$1" ds="$2" dds="$3" sroot="$4" depth="$5"
  if [ -n "$ds" ]; then export DSA_DARKSTORE_ROOT="$ds"; else unset DSA_DARKSTORE_ROOT; fi
  if [ -n "$dds" ]; then export DSA_DDS_ROOT="$dds"; else unset DSA_DDS_ROOT; fi
  export DSA_AUDIT_ROOT="$aroot"
  export DSA_SOURCE_SEARCH_ROOT="$sroot"
  export DSA_SOURCE_SEARCH_DEPTH="$depth"
  AUDIT_OUT="$("$AUDIT_SCRIPT" 2>&1)"
  AUDIT_RC=$?
}

# status_of <output> → статус из строки "ИТОГ: ..." без пояснительной скобки
status_of() { printf '%s\n' "$1" | sed -n 's/^ИТОГ: //p' | head -n1 | sed 's/ (.*$//'; }

check() { # <id> <описание> <входные условия> <ожидаемый статус> <ожидаемый exit> <факт.статус> <факт.exit>
  local id="$1" desc="$2" input="$3" exp_status="$4" exp_rc="$5" act_status="$6" act_rc="$7"
  echo "------------------------------------------------------------------"
  echo "SCENARIO $id — $desc"
  echo "  входные условия:   $input"
  echo "  ожидаемый статус:  $exp_status (exit $exp_rc)"
  echo "  фактический статус:$act_status (exit $act_rc)"
  if [ "$act_status" = "$exp_status" ] && [ "$act_rc" = "$exp_rc" ]; then
    echo "  результат:         OK"
    PASSED=$((PASSED + 1))
  else
    echo "  результат:         MISMATCH"
    echo "  ---- вывод скрипта ----"
    printf '%s\n' "$AUDIT_OUT" | sed 's/^/  | /'
    echo "  -----------------------"
    FAILED=$((FAILED + 1))
  fi
}

# ─── общая база ──────────────────────────────────────────────────────────────
mkdir -p "$TMPROOT/repos" "$TMPROOT/empty"
SHA_DARKSTORE="$(make_repo "$TMPROOT/repos/darkStore" 'git@github.com:goshva/darkStoreBB.git')"
SHA_DDS="$(make_repo "$TMPROOT/repos/dds" 'git@github.com:goshva/dds.git')"
make_docs_root "$TMPROOT/base" "$SHA_DARKSTORE" "$SHA_DDS"

echo "=================================================================="
echo " Тесты аудит-скрипта migration docs"
echo " скрипт:     $AUDIT_SCRIPT"
echo " временный:  $TMPROOT"
echo " baseline:   darkStore=$SHA_DARKSTORE dds=$SHA_DDS"
echo "=================================================================="

# ─── S1. все документы существуют и ссылки корректны ─────────────────────────
cp -R "$TMPROOT/base" "$TMPROOT/s1"
run_audit "$TMPROOT/s1" "" "" "$TMPROOT/repos" 2
check "S1" "все документы существуют и ссылки корректны" \
  "docs полные; ссылки [docs/MIGRATION_AUDIT.md] и [../MIGRATION.md] разрешаются; репозитории чистые" \
  "PASS" "0" "$(status_of "$AUDIT_OUT")" "$AUDIT_RC"

# ─── S2. отсутствует один из документов ──────────────────────────────────────
cp -R "$TMPROOT/base" "$TMPROOT/s2"
rm -f "$TMPROOT/s2/docs/MIGRATION_AUDIT.md"
run_audit "$TMPROOT/s2" "" "" "$TMPROOT/repos" 2
check "S2" "отсутствует один из документов" \
  "удалён docs/MIGRATION_AUDIT.md" \
  "FAIL" "1" "$(status_of "$AUDIT_OUT")" "$AUDIT_RC"

# ─── S3. битая локальная markdown-ссылка ─────────────────────────────────────
cp -R "$TMPROOT/base" "$TMPROOT/s3"
printf '\nБитая ссылка: [нет файла](docs/NOT_EXISTS.md)\n' >> "$TMPROOT/s3/MIGRATION.md"
run_audit "$TMPROOT/s3" "" "" "$TMPROOT/repos" 2
check "S3" "битая локальная Markdown-ссылка" \
  "в MIGRATION.md добавлена ссылка [нет файла](docs/NOT_EXISTS.md)" \
  "FAIL" "1" "$(status_of "$AUDIT_OUT")" "$AUDIT_RC"

# ─── S4. внешняя HTTPS-ссылка ────────────────────────────────────────────────
cp -R "$TMPROOT/base" "$TMPROOT/s4"
printf '\nВнешняя ссылка: [DDS](https://github.com/goshva/dds)\n' >> "$TMPROOT/s4/MIGRATION.md"
run_audit "$TMPROOT/s4" "" "" "$TMPROOT/repos" 2
check "S4" "внешняя HTTPS-ссылка" \
  "добавлена ссылка [DDS](https://github.com/goshva/dds); URL не считается локальным путём" \
  "PASS" "0" "$(status_of "$AUDIT_OUT")" "$AUDIT_RC"

# ─── S5. planned-путь ────────────────────────────────────────────────────────
cp -R "$TMPROOT/base" "$TMPROOT/s5"
printf '\nПланируемый путь: [core](packages/superset-core/src/index.ts)\n' >> "$TMPROOT/s5/MIGRATION.md"
run_audit "$TMPROOT/s5" "" "" "$TMPROOT/repos" 2
check "S5" "planned-путь (ещё не существующая цель миграции)" \
  "ссылка на packages/superset-core/src/index.ts; путь не существует и относится к planned" \
  "PASS WITH WARNINGS" "3" "$(status_of "$AUDIT_OUT")" "$AUDIT_RC"

# ─── S6. корректные DSA_DARKSTORE_ROOT / DSA_DDS_ROOT ────────────────────────
cp -R "$TMPROOT/base" "$TMPROOT/s6"
run_audit "$TMPROOT/s6" "$TMPROOT/repos/darkStore" "$TMPROOT/repos/dds" "$TMPROOT/empty" 2
check "S6" "заданы корректные DSA_DARKSTORE_ROOT и DSA_DDS_ROOT" \
  "обе переменные указывают на валидные git-репозитории с ожидаемым remote" \
  "PASS" "0" "$(status_of "$AUDIT_OUT")" "$AUDIT_RC"

# ─── S7. неверный путь исходного репозитория ─────────────────────────────────
cp -R "$TMPROOT/base" "$TMPROOT/s7"
mkdir -p "$TMPROOT/not-a-repo"
run_audit "$TMPROOT/s7" "" "$TMPROOT/not-a-repo" "$TMPROOT/repos" 2
check "S7" "задан неверный путь исходного репозитория" \
  "DSA_DDS_ROOT=$TMPROOT/not-a-repo — существующий каталог, не являющийся git-репозиторием" \
  "FAIL" "1" "$(status_of "$AUDIT_OUT")" "$AUDIT_RC"

# ─── S8. Windows-путь в документе ────────────────────────────────────────────
cp -R "$TMPROOT/base" "$TMPROOT/s8"
printf '\nПуть источника: `D:\\soft\\fixture\\repo`\n' >> "$TMPROOT/s8/MIGRATION.md"
run_audit "$TMPROOT/s8" "" "" "$TMPROOT/repos" 2
check "S8" "в документе присутствует абсолютный Windows-путь" \
  "в MIGRATION.md добавлена строка с D:\\soft\\fixture\\repo" \
  "PASS WITH WARNINGS" "3" "$(status_of "$AUDIT_OUT")" "$AUDIT_RC"

# ─── S9. незакоммиченные изменения в исходном репозитории ────────────────────
cp -R "$TMPROOT/base" "$TMPROOT/s9"
cp -R "$TMPROOT/repos/darkStore" "$TMPROOT/s9-dirty-repo"
printf 'dirty\n' >> "$TMPROOT/s9-dirty-repo/file.txt"
run_audit "$TMPROOT/s9" "$TMPROOT/s9-dirty-repo" "$TMPROOT/repos/dds" "$TMPROOT/empty" 2
check "S9" "исходный репозиторий имеет незакоммиченные изменения" \
  "копия darkStore с изменённым отслеживаемым файлом; DDS чист" \
  "FAIL" "1" "$(status_of "$AUDIT_OUT")" "$AUDIT_RC"

# ─── S10. отсутствует доступ к исходному репозиторию ─────────────────────────
cp -R "$TMPROOT/base" "$TMPROOT/s10"
run_audit "$TMPROOT/s10" "" "" "$TMPROOT/empty" 2
check "S10" "отсутствует доступ к исходному репозиторию" \
  "переменные не заданы, DSA_SOURCE_SEARCH_ROOT пуст — репозитории не обнаруживаются" \
  "UNVERIFIED" "2" "$(status_of "$AUDIT_OUT")" "$AUDIT_RC"

# ─── итог ────────────────────────────────────────────────────────────────────
echo "=================================================================="
echo " ИТОГ ТЕСТОВ"
echo "=================================================================="
echo "  пройдено:  $PASSED"
echo "  провалено: $FAILED"
if [ "$FAILED" -gt 0 ]; then
  echo "РЕЗУЛЬТАТ: FAIL"
  exit 1
fi
echo "РЕЗУЛЬТАТ: PASS"
exit 0
