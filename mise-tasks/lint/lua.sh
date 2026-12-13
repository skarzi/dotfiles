#!/usr/bin/env bash
# shellcheck shell=bash
# MISE description="Lint and fix Lua files."

set -euo pipefail

target_files=("${@:-nvim/}")

stylua_args=(--respect-ignores --verify)

selene "${target_files[@]}"
if ! stylua "${stylua_args[@]}" --check "${target_files[@]}"; then
  stylua "${stylua_args[@]}" "${target_files[@]}"
  exit 1
fi
