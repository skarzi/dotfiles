#!/usr/bin/env bash
# shellcheck shell=bash
# MISE description="Lint and fix TOML files."

set -euo pipefail

format_status=0
uv run tombi format --check "$@" > /dev/null 2>&1 || format_status=$?
uv run tombi format "$@"

lint_status=0
uv run tombi lint "$@" || lint_status=$?

if ((format_status != 0)); then
  exit "${format_status}"
fi
exit "${lint_status}"
