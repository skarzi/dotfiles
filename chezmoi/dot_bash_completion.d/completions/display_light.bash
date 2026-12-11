# shellcheck shell=bash

_complete_display_light() {
  if [[ "${COMP_CWORD}" -eq 1 ]]; then
    mapfile -t COMPREPLY < <(
      compgen -W "toggle get set auto" -- "${COMP_WORDS[COMP_CWORD]}" || true
    )
    return 0
  fi
  if [[ "${COMP_CWORD}" -eq 2 && "${COMP_WORDS[1]}" == "auto" ]]; then
    mapfile -t COMPREPLY < <(
      compgen -W "get enable disable" -- "${COMP_WORDS[COMP_CWORD]}" || true
    )
    return 0
  fi
  COMPREPLY=()
}

complete -F _complete_display_light display_light
