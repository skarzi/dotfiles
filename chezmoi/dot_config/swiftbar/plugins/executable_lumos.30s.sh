#!/usr/bin/env bash
# shellcheck shell=bash

# Displays Lumos status in SwiftBar and handles its duration dialogs.

# <swiftbar.refreshOnOpen>true</swiftbar.refreshOnOpen>
# <swiftbar.hideAbout>true</swiftbar.hideAbout>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideLastUpdated>true</swiftbar.hideLastUpdated>
# <swiftbar.hideDisablePlugin>true</swiftbar.hideDisablePlugin>
# <swiftbar.hideSwiftBar>true</swiftbar.hideSwiftBar>

set -euo pipefail

readonly LUMOS_BASH='/opt/homebrew/bin/bash'
readonly LUMOS_SCRIPT="${HOME}/dotfiles/bin/darwin/lumos.sh"

# Shows a native error alert.
# Arguments:
#   ${1}: Diagnostic whose first line is shown in the alert.
# Outputs:
#   Writes the first line to stderr if the alert fails.
# Returns:
#   0 after reporting the error.
show_action_error() {
  local message="${1%%$'\n'*}"
  message="${message:-The Lumos action failed.}"
  osascript -e '
on run argv
  activate
  display alert "Lumos" message (item 1 of argv) as warning
end run' -- "${message}" > /dev/null || printf '%s\n' "${message}" >&2
  return 0
}

# Prompts for a duration and runs the requested Lumos action.
# Globals:
#   LUMOS_BASH and LUMOS_SCRIPT.
# Arguments:
#   ${1}: The action, either start or adjust.
# Outputs:
#   Reports failures in an alert or on stderr.
# Returns:
#   0 on success or cancellation, 1 on failure, or 2 for an invalid action.
run_duration_action() {
  local prompt default_duration dialog_reply duration diagnostic
  local -a arguments
  case "${1}" in
    start)
      prompt='Keep this Mac and its display awake for how long?'
      default_duration='1h'
      arguments=(start --if-idle -d)
      ;;
    adjust)
      prompt='Add or remove time, for example +15m or -1h 30m.'
      default_duration='+15m'
      arguments=(adjust)
      ;;
    *) return 2 ;;
  esac

  if ! command -v osascript > /dev/null 2>&1; then
    printf '%s\n' 'Cannot open the Lumos duration dialog because osascript is unavailable.' >&2
    return 1
  fi

  if ! dialog_reply="$(osascript -e '
on run argv
  activate
  try
    set response to display dialog (item 1 of argv) default answer (item 2 of argv) ¬
      with title "Lumos" buttons {"Cancel", "OK"} default button "OK" cancel button "Cancel"
    return "confirmed:" & text returned of response
  on error number -128
    return "cancelled"
  end try
end run' -- "${prompt}" "${default_duration}" 2>&1)"; then
    show_action_error "${dialog_reply}"
    return 1
  fi
  case "${dialog_reply}" in
    cancelled) return 0 ;;
    confirmed:*) duration="${dialog_reply#confirmed:}" ;;
    *)
      show_action_error 'Could not read the duration from the dialog.'
      return 1
      ;;
  esac

  if ! diagnostic="$("${LUMOS_BASH}" "${LUMOS_SCRIPT}" "${arguments[@]}" "${duration}" 2>&1)"; then
    show_action_error "${diagnostic}"
    return 1
  fi
  return 0
}

# Builds the menu from the current Lumos status.
# Globals:
#   LUMOS_BASH, LUMOS_SCRIPT, BASH_SOURCE, and PWD.
# Outputs:
#   Writes the SwiftBar menu to stdout when status is available.
# Returns:
#   0 after writing the menu or if status is unavailable, 1 on a write failure.
render_menu() {
  local details short_status remaining=""
  local plugin_path lumos_action duration_action
  local action_options='terminal=false refresh=true'
  local is_assertion_running=false
  # Use the same nf-fa-wand_sparkles glyph (U+EF15) as tmux and Starship.
  local icon='' title_options='font=HackNF-Regular'

  if ! details="$("${LUMOS_BASH}" "${LUMOS_SCRIPT}" status 2> /dev/null)"; then
    return 0
  fi

  if [[ "${details}" == 'Lumos active: '[0-9]* ]]; then
    if ! short_status="$("${LUMOS_BASH}" "${LUMOS_SCRIPT}" status --short 2> /dev/null)"; then
      return 0
    fi
    # Reread the details if the session ended or changed kinds.
    if [[ "${short_status}" == [0-9]* || "${short_status}" == '<1m' ]]; then
      remaining="${short_status%% (*}"
    elif ! details="$("${LUMOS_BASH}" "${LUMOS_SCRIPT}" status 2> /dev/null)"; then
      return 0
    fi
  fi

  lumos_action="bash=\"${LUMOS_BASH}\" param0=\"${LUMOS_SCRIPT}\""
  plugin_path="${BASH_SOURCE[0]}"
  if [[ "${plugin_path}" != /* ]]; then
    plugin_path="${PWD}/${plugin_path}"
  fi
  duration_action="bash=\"${LUMOS_BASH}\" param0=\"${plugin_path}\""
  if [[ "${details}" == 'Lumos active: '*
    || "${details}" == 'Lumos expired, but caffeinate is still running.'* ]]; then
    is_assertion_running=true
    title_options+=' color=#3A382F,#FFFCE8'
  fi

  printf '%s%s | dropdown=false %s\n---\n' \
    "${icon}" "${remaining:+ ${remaining}}" "${title_options}" || return 1
  printf '%s\n' "${details#Lumos active: }" || return 1
  if [[ "${is_assertion_running}" == true ]]; then
    printf 'Stop | %s param1=stop %s\n' "${lumos_action}" "${action_options}" || return 1
  fi
  if [[ -n "${remaining}" ]]; then
    printf 'Adjust time… | %s param1=adjust %s\n' \
      "${duration_action}" "${action_options}" || return 1
  elif [[ "${details}" == 'Lumos inactive' ]]; then
    printf 'Start with display awake… | %s param1=start %s\n' \
      "${duration_action}" "${action_options}" || return 1
  fi
  printf 'Bedtime (12h) | %s param1=bedtime %s\n' "${lumos_action}" "${action_options}" || return 1
  return 0
}

# Dispatches a duration action or renders the menu.
# Arguments:
#   ${1}: Optional action name, either start or adjust.
# Outputs:
#   Writes the menu to stdout or reports action failures in an alert or on stderr.
# Returns:
#   The exit status of the action or menu render.
main() {
  if ((${#} > 0)); then
    run_duration_action "${1}"
  else
    render_menu
  fi
  return "${?}"
}

# Bash 3.2 treats the empty argument list as unset with nounset enabled.
if ((${#} == 0)); then
  main
else
  main "${@}"
fi
