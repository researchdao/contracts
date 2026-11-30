#!/usr/bin/env bash
# Runs `forge coverage` and fails unless every contract under contracts/ (test helpers excluded)
# has 100% line, statement, branch and function coverage. Extra arguments go to `forge coverage`.
set -euo pipefail

report=$(forge coverage --report summary --no-match-coverage '(^|/)(test|script|lib)/' "$@")
echo "$report"

rows=$(grep -E '^\| contracts/' <<<"$report" || true)
if [ -z "$rows" ]; then
    echo "error: no coverage rows found for contracts/" >&2
    exit 1
fi

status=0
while IFS= read -r row; do
    file=$(awk -F'|' '{ gsub(/ /, "", $2); print $2 }' <<<"$row")
    pairs=$(grep -oE '\([0-9]+/[0-9]+\)' <<<"$row" || true)
    if [ "$(grep -c . <<<"$pairs")" -ne 4 ]; then
        echo "error: unexpected coverage row format: $row" >&2
        exit 1
    fi
    for metric in lines statements branches functions; do
        pair=$(head -n1 <<<"$pairs")
        pairs=$(tail -n +2 <<<"$pairs")
        covered=${pair#(}
        covered=${covered%%/*}
        total=${pair##*/}
        total=${total%)}
        if [ "$covered" != "$total" ]; then
            echo "error: $file $metric coverage is $covered/$total, expected 100%" >&2
            status=1
        fi
    done
done <<<"$rows"

if [ "$status" -eq 0 ]; then
    echo "Coverage check passed: 100% lines, statements, branches and functions."
fi
exit "$status"
