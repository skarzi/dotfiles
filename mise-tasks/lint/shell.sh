#!/usr/bin/env bash
# shellcheck shell=bash
# MISE description="Lint and fix shell scripts."

set -euo pipefail

if (($# == 0)); then
  mapfile -t target_files < <(
    find . -type f \( -name '*.sh' -o -name '*.bash' \) \
      | { grep -Ev '(\.vim/bundle/|spec/)' || true; } \
      | sort
  )
else
  target_files=("$@")
fi

if ((${#target_files[@]} == 0)); then
  exit 0
fi

shellcheck "${target_files[@]}"
shfmt --write --diff "${target_files[@]}"
