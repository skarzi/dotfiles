#!/usr/bin/env bash
# shellcheck shell=bash

set -eufo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "keyboard_light: This script supports macOS only." >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR
readonly OBJC_SOURCE="${SCRIPT_DIR}/keyboard_light.m"
readonly HELPER_BINARY="${HOME}/.local/bin/keyboard_light"

# shellcheck disable=SC2034  # Used by `lib/light_common.sh`.
{
  readonly LIGHT_NAME="keyboard_light"
  readonly BRIGHTNESS_CACHE_FILE="${HOME}/.cache/keyboard-light-brightness"
  readonly OFF_THRESHOLD="0.01"
  readonly DEFAULT_BRIGHTNESS="0.25"
  readonly DEFAULT_COMMAND="toggle"
}

# clang + Foundation works; this machine's Swift toolchain cannot import Foundation.
compile_if_stale() {
  if [[ -x "${HELPER_BINARY}" && ! "${OBJC_SOURCE}" -nt "${HELPER_BINARY}" ]]; then
    return 0
  fi
  mkdir -p "$(dirname "${HELPER_BINARY}")"
  clang -fobjc-arc -O2 -framework Foundation -o "${HELPER_BINARY}" "${OBJC_SOURCE}"
}

# Print the current keyboard backlight brightness.
# Arguments:
#   ${1}: optional bedtime keyboard ID.
# Outputs:
#   brightness (0.0000-1.0000) to STDOUT
get_brightness() {
  if (($# == 0)); then
    "${HELPER_BINARY}" get
  else
    local settings
    settings="$("${HELPER_BINARY}" bedtime get "${1}")" || return 1
    printf '%s\n' "${settings%% *}"
  fi
}

# Set the keyboard backlight brightness, without validation or caching.
# Arguments:
#   ${1}: brightness (0.0-1.0)
#   ${2}: optional bedtime keyboard ID.
apply_brightness() {
  if (($# == 1)); then
    "${HELPER_BINARY}" set "${1}"
  else
    "${HELPER_BINARY}" bedtime set "${2}" "${1}"
  fi
}

# shellcheck source=/dev/null  # Lib sits next to the script.
source "${SCRIPT_DIR}/lib/light_common.sh"
compile_if_stale
if [[ "${1:-}" == bedtime ]]; then
  if [[ "${2:-}" == set && $# -eq 4 ]]; then
    set_brightness "${4}" "${3}"
    exit "${?}"
  fi
  exec "${HELPER_BINARY}" "${@}"
fi
main "$@"
