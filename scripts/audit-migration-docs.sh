#!/usr/bin/env bash
# audit-migration-docs.sh — самопроверка документов MIGRATION.md / docs/MIGRATION_AUDIT.md (TASK-002)
# Проверки: существование документов, разрешение упоминаемых путей исходников,
# отсутствие секретов, неизменность исходных репозиториев.
set -u

DSA="$(cd "$(dirname "$0")/.." && pwd)"
DARKSTORE="/d/soft/js/darkStoreBB"
DDS="/d/soft/bun/stat/dds"
DOCS=("$DSA/MIGRATION.md" "$DSA/docs/MIGRATION_AUDIT.md")
FAIL=0

echo "== 1. Документы существуют =="
for f in "${DOCS[@]}"; do
  if [ -f "$f" ]; then echo "OK   $f"; else echo "FAIL $f"; FAIL=1; fi
done

echo
echo "== 2. Относительные ссылки вида \`path/file.ext\` из MIGRATION.md =="
# Извлекаем backtick-путя без диска и проверяем только пути внутри dsa (остальные — внешние источники).
grep -oE '`[A-Za-z0-9_./-]+\.(ts|js|json|md|sql|cjs|html)`' "$DSA/MIGRATION.md" | tr -d '`' | sort -u | while read -r p; do
  case "$p" in
    apps/*|packages/*|src/*|tests/*|scripts/*|docs/*|configs/*) ;; # planned target paths, existence not required yet
    *) echo "external-path: $p" ;;
  esac
done

echo
echo "== 3. Упомянутые пути darkStore существуют =="
check() { # rel path, repo root
  if [ -e "$2/$1" ]; then echo "OK   $1"; else echo "FAIL $1"; FAIL=1; fi
}
for p in chrome-extension/manifest.json chrome-extension/background.js chrome-extension/bridge.js \
         chrome-extension/inject.js chrome-extension/history.js chrome-extension/popup.js \
         chrome-extension/superset-core.js superset-core.js history.js index.html ds_snapshot.cjs \
         ds_audit.cjs ds_selfcheck.cjs SUPERSET_BRIDGE.md TODO.md PLAN_STRATEGY2.md; do
  check "$p" "$DARKSTORE"
done

echo
echo "== 4. Упомянутые пути DDS существуют =="
for p in src/store.ts src/discovery.ts src/config.ts src/superset.ts src/cli.ts \
         src/phase1-4/catalog-sync.ts src/phase1-4/model.ts src/phase1-4/validate.ts \
         src/phase1-4/tests/sqlite-readonly.test.ts \
         src/server/index.ts src/server/app.ts src/server/routes.ts src/server/api.ts \
         src/server/sources.ts src/server/services/read-models.ts \
         src/forecasting/analytics/canonical-dataset/builder.ts \
         src/forecasting/analytics/canonical-dataset/source-loader.ts \
         src/forecasting/analytics/expansion/history-builder.ts \
         src/forecasting/cli/canonical.ts \
         src/forecasting/storage/sqlite/migrations/sql/001_init.sql \
         src/forecasting/shadow/pipeline.ts src/forecasting/shadow/store.ts \
         src/forecasting/ingestion/importer.ts src/forecasting/reconciliation/normalizer.ts \
         tools/redact-pii.ts tests/forecasting/canonical-dataset.test.ts \
         tests/forecasting/adaptive-baseline-contract.test.ts tests/forecasting/statistics-contract.test.ts \
         tests/server/api.test.ts tests/server/hardening.test.ts tests/server/ui-3.test.ts \
         tests/web/api-client.test.ts reports/har-sync-audit/har-chartdata.json \
         reports/forecasting/stage-3.2/canonical-dataset-summary.json \
         reports/forecasting/stage-3.4.5/variant-comparison.json \
         docs/forecasting/contracts/metrics-contract.md .gitignore package.json bun.lock package-lock.json; do
  check "$p" "$DDS"
done

echo
echo "== 5. Секреты/cookies в новых документах =="
if grep -nEi 'csrftoken=[A-Za-z0-9]{8,}|Authorization:[[:space:]]*Bearer[[:space:]]+[A-Za-z0-9._-]{8,}|password[[:space:]]*[:=][[:space:]]*"[^"$]{6,}"' "${DOCS[@]}"; then
  echo "FAIL найдены похожие на секреты строки"; FAIL=1
else
  echo "OK совпадений нет"
fi

echo
echo "== 6. Незменность исходных репозиториев =="
for r in "$DARKSTORE" "$DDS"; do
  out=$(git -C "$r" status --porcelain | grep -v '^?? docs/ui/audit/$' || true)
  if [ -z "$out" ]; then echo "OK   $r чист (игнорируется известный untracked docs/ui/audit/)"; else echo "FAIL $r:"; echo "$out"; FAIL=1; fi
done

echo
echo "== 7. Структура markdown =="
FENCE=$(printf '^```')
for f in "${DOCS[@]}"; do
  fences=$(grep -c "$FENCE" "$f" || true)
  if [ $((fences % 2)) -eq 0 ]; then
    echo "OK   $f: fenced-блоки сбалансированы ($fences)"
  else
    echo "FAIL $f: нечётное число fenced-маркеров"
    FAIL=1
  fi
done

echo
if [ "$FAIL" -eq 0 ]; then echo "AUDIT RESULT: PASS"; else echo "AUDIT RESULT: FAIL"; fi
exit "$FAIL"
