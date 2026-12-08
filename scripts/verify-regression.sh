#!/usr/bin/env bash
#
# verify-regression.sh — every deterministic-code check this repo can run
# without a live Figma session, in one command.
#
# Three real bugs (font-suffix stripping, instance recolor, the pdftocairo
# vector-crop flags that turn out not to work) were all found by hand,
# running the whole pipeline against real documents. This runs the
# synthetic-fixture regression suite for that same class of bug — see
# docs/specs/regression-harness/spec.md — plus every existing test/lint/
# typecheck command, so nobody has to remember five commands across two
# languages and three directories. Building or clicking anything inside
# Figma Desktop stays manual; nothing here can automate that.
#
# Usage: ./scripts/verify-regression.sh
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
cd "$ROOT"

# Python: $PYTHON if set, else the venv the README's Install section sets up,
# else python3 on PATH, as long as pdf2figma is installed in it.
if [ -z "${PYTHON:-}" ]; then
    if [ -x .venv/bin/python ]; then
        PYTHON=".venv/bin/python"
    else
        PYTHON="python3"
    fi
fi
"$PYTHON" -c 'import pdf2figma' 2>/dev/null || {
    echo "error: no Python with pdf2figma installed (tried: $PYTHON)." >&2
    echo "Set PYTHON=/path/to/python, or see README.md's Install section." >&2
    exit 1
}
export PYTHON

command -v node >/dev/null 2>&1 || { echo "error: node not found." >&2; exit 1; }

echo "-- python: pytest --" >&2
"$PYTHON" -m pytest -q

echo "-- python: ruff --" >&2
"$PYTHON" -m ruff check src tests

echo "-- python: mypy --strict --" >&2
"$PYTHON" -m mypy

echo "-- emitter: npm test (runs tsc first) --" >&2
( cd emitter && npm test --silent )

echo "-- figma-plugin: tsc --noEmit --" >&2
( cd figma-plugin && npx tsc --noEmit )

echo
echo "-- all regression checks passed, no Figma session required --"
