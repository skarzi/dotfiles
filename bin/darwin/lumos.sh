#!/usr/bin/env bash
# shellcheck shell=bash

# Keeps the Mac awake: a stateful wrapper around `caffeinate` (Bash 5.3+).

if ((BASH_VERSINFO[0] < 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] < 3))); then
  printf 'lumos: Bash 5.3 or newer is required.\n' >&2
  exit 1
fi

# Loads the private modules in the current shell using scoped arguments.
# Globals:
#   BASH_SOURCE (read).
# Returns:
#   1 if a module cannot be loaded, with its path printed to stderr.
_lumos_load_modules() {
  case "${BASH_SOURCE[0]}" in
    */*) set -- "${BASH_SOURCE[0]%/*}/lib/lumos" ;;
    *) set -- ./lib/lumos ;;
  esac
  set -- "${1}/session.sh" "${1}/bedtime.sh" "${1}/cli.sh"
  while ((${#} > 0)); do
    # shellcheck source=/dev/null  # The module path depends on the entry point.
    if [[ ! -f "${1}" || ! -r "${1}" ]] || ! source -- "${1}"; then
      printf 'lumos: Cannot load module %s.\n' "${1}" >&2
      return 1
    fi
    shift
  done
  return 0
}

if ! _lumos_load_modules; then
  unset -f _lumos_load_modules
  if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    exit 1
  fi
  return 1
fi
unset -f _lumos_load_modules

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  set -euo pipefail
  main "${@}"
fi
