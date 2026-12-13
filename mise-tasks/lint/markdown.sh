#!/usr/bin/env bash
# shellcheck shell=bash
# MISE description="Lint and fix Markdown files."

set -euo pipefail

if (($# == 0)); then
  target_files=()
  while IFS= read -r -d '' file_path; do
    if [[ -f "${file_path}" ]]; then
      target_files+=("${file_path}")
    fi
  done < <(git ls-files -z --cached --others --exclude-standard -- '*.md')
else
  target_files=("$@")
fi

if ((${#target_files[@]} == 0)); then
  exit 0
fi

exec npm run lint:md -- "${target_files[@]}"
