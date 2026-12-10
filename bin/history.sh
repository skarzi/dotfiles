#!/usr/bin/env bash
# shellcheck shell=bash

# Shares Bash history across sessions while keeping this session's commands last
# (first on up arrow). Must be sourced by an interactive shell; re-sourcing is a
# no-op and an empty `${HISTFILE}` disables syncing.
#
# Strips `ignoredups`/`erasedups` from `${HISTCONTROL}` (`ignoreboth` becomes
# `ignorespace`) so repeats still advance `HISTCMD`; `__hist_sync` handles
# deduplication. Keeps session commands in memory (`__hist_session`) to survive
# `${TMPDIR}` sweeps.
#
# NOTE: Quoted newlines split into separate entries; `HISTTIMEFORMAT` breaks
# deduplication.

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  echo "Error: ${0} must be sourced, not executed." >&2
  exit 1
fi

if declare -F __hist_sync > /dev/null; then
  return 0
fi

declare -ga __hist_session=()
__hist_load_file="${TMPDIR:-/tmp}/.bash_session_history.${$}.load"
# Create load file privately; `__hist_sync` skips syncing if unwritable.
(umask 077 && : >> "${__hist_load_file}") 2> /dev/null || :

# Removes `ignoredups` and `erasedups` from `${HISTCONTROL}` (keeps `ignorespace`).
# Globals:
#   HISTCONTROL (read-write)
# Returns:
#   0 always.
__hist_normalize_histcontrol() {
  local padded_histcontrol=":${HISTCONTROL-}:"
  if [[ -z "${HISTCONTROL-}" ]] || [[ "${padded_histcontrol}" != *":ignoredups:"* && "${padded_histcontrol}" != *":erasedups:"* && "${padded_histcontrol}" != *":ignoreboth:"* ]]; then
    return 0
  fi

  local IFS=':'
  local -a histcontrol_options
  read -ra histcontrol_options <<< "${HISTCONTROL}"

  local -a kept_options=()
  local has_ignorespace=false
  local option
  for option in "${histcontrol_options[@]}"; do
    case "${option}" in
      ignoreboth | ignorespace)
        if [[ "${has_ignorespace}" == "false" ]]; then
          kept_options+=("ignorespace")
          has_ignorespace=true
        fi
        ;;
      ignoredups | erasedups | '') ;;
      *)
        kept_options+=("${option}")
        ;;
    esac
  done

  HISTCONTROL="${kept_options[*]}"
  return 0
}

# Syncs in-memory history with `${HISTFILE}` and preserves `${?}`.
# Globals:
#   HISTCMD (read)
#   HISTCONTROL (read-write)
#   HISTFILE (read)
#   __hist_load_file (read)
#   __hist_seen (read-write)
#   __hist_session (read-write)
# Returns:
#   Exit status seen on entry.
__hist_sync() {
  local exit_status="${?}"
  local command_text
  local -a awk_inputs=("-")

  # Skip when history is disabled or the load file is unwritable.
  if [[ -z "${HISTFILE-}" ]]; then
    return "${exit_status}"
  fi
  if [[ ! -e "${__hist_load_file}" ]]; then
    if ! (umask 077 && : >| "${__hist_load_file}") 2> /dev/null; then
      return "${exit_status}"
    fi
  elif ! { : >> "${__hist_load_file}"; } 2> /dev/null; then
    return "${exit_status}"
  fi

  __hist_normalize_histcontrol

  # First prompt only sets `__hist_seen`; later `HISTCMD` grows on kept commands.
  if ((HISTCMD > ${__hist_seen:-HISTCMD})); then
    # NOTE: `fc -ln -1` returns the wrong entry in `PROMPT_COMMAND`; strip `history 1`.
    command_text="$(HISTTIMEFORMAT='' history 1)"
    command_text="${command_text#"${command_text%%[![:space:]]*}"}"
    command_text="${command_text#[0-9]*[* ] }"
    if [[ -n "${command_text}" ]]; then
      __hist_session+=("${command_text}")
    fi
  fi

  history -a "${HISTFILE}" 2> /dev/null || :

  if [[ -r "${HISTFILE}" ]]; then
    awk_inputs+=(is_global_history=1 "${HISTFILE}")
  fi

  # Deduplicate global + session (last wins) in one awk pass over `${HISTFILE}`.
  # NOTE: `history -r` requires a regular file, not a process substitution.
  if {
    if ((${#__hist_session[@]} > 0)); then
      printf '%s\n' "${__hist_session[@]}"
    fi
  } | awk -- '
    !is_global_history {
      session_commands[++session_command_count] = $0
      session_last_index[$0] = session_command_count
      next
    }
    {
      global_commands[++global_command_count] = $0
      global_last_index[$0] = global_command_count
    }
    END {
      for (command_index = 1; command_index <= global_command_count; command_index++) {
        command = global_commands[command_index]
        if (global_last_index[command] == command_index && !(command in session_last_index)) {
          print command
        }
      }
      for (command_index = 1; command_index <= session_command_count; command_index++) {
        command = session_commands[command_index]
        if (session_last_index[command] == command_index) {
          print command
        }
      }
    }
  ' "${awk_inputs[@]}" >| "${__hist_load_file}" 2> /dev/null; then
    history -c
    history -r "${__hist_load_file}"
  fi

  __hist_seen="${HISTCMD}"
  return "${exit_status}"
}

# Removes this session's load file.
# Globals:
#   __hist_load_file (read)
# Returns:
#   0 always.
__hist_cleanup() {
  rm -f "${__hist_load_file}"
  return 0
}

PROMPT_COMMAND="__hist_sync${PROMPT_COMMAND:+; ${PROMPT_COMMAND}}"
# NOTE: Replaces any existing `EXIT` trap.
trap '__hist_cleanup' EXIT
