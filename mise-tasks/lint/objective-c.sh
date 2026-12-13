#!/usr/bin/env bash
# shellcheck shell=bash
# MISE description="Lint and fix Objective-C files."

set -euo pipefail

if (($# == 0)); then
  mapfile -t target_files < <(find . -type f -name '*.m' | sort)
else
  target_files=("$@")
fi

if ((${#target_files[@]} == 0)); then
  exit 0
fi

if ! clang-format --dry-run --Werror "${target_files[@]}"; then
  clang-format -i "${target_files[@]}"
  exit 1
fi
