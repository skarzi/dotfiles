# shellcheck shell=bash
# shellcheck disable=SC2154  # Session globals are assigned by read_session in session.sh.

# Parses Lumos arguments, dispatches commands, and formats their output.

# Prints the one-line synopsis to STDOUT.
usage() {
  echo "Usage: lumos {start|adjust|watch|run|stop|status|bedtime|help} [args]" || return 1
  return 0
}

# Prints the full help text to STDOUT.
command_help() {
  cat << 'EOF'
Usage: lumos <command> [options]

  lumos start [--if-idle] [-d|--display] <duration>
                                            Start a timed session.
  lumos adjust <+|-duration>                Add or remove time (timed sessions).
  lumos watch [-d|--display] <pid>          Stay awake while <pid> is running.
  lumos run [-d|--display] -- <command...>  Stay awake while <command> runs.
  lumos stop                                Stop the session.
  lumos status [--short]                    Show the session (--short: compact).
  lumos bedtime [duration]                  Dim the lights, stay awake (12h).
  lumos help                                Show this help.

Durations: 30s, 15m, 1h30m, '2d 3h 45m'. Use each unit at most once in
d, h, m, s order. Timed status shows the local expiry above 30m remaining.
`-d` also keeps the display on. `--if-idle` requires any existing Lumos
assertion to be stopped first. Bedtime restores saved brightness levels
that are still dimmed and restores automatic brightness settings. It dims
the keyboard only when its brightness level and automatic mode can be restored.
If cleanup is interrupted, the next stop or replacement retries it.
`run` fails while a session is active. `-i` does not block clamshell sleep on
battery (`caffeinate -s` needs AC power).
EOF
  return "${?}"
}

# Prints `lumos: ` and the message `${1}` to STDERR.
print_error() {
  printf 'lumos: %s\n' "${1}" >&2
  return "${?}"
}

# Prints the message `${1}` and the synopsis to STDERR.
report_bad_arguments() {
  print_error "${1}"
  usage >&2
  return "${?}"
}

# Prints the seconds in `${1}`, a duration like `30s`, `1h30m` or `2d 3h 45m`.
# Returns 1 for invalid durations.
parse_duration() {
  local duration_text="${1:-}" amount='[1-9][0-9]{0,5}' gap='[[:blank:]]*'
  local days hours minutes seconds
  local duration_pattern="^(${amount}d)?(${gap}${amount}h)?(${gap}${amount}m)?(${gap}${amount}s)?$"

  if ! [[ "${duration_text}" == [1-9]* && "${duration_text}" =~ ${duration_pattern} ]]; then
    return 1
  fi
  days="${BASH_REMATCH[1]%d}"
  hours="${BASH_REMATCH[2]%h}"
  minutes="${BASH_REMATCH[3]%m}"
  seconds="${BASH_REMATCH[4]%s}"
  echo "$((days * 86400 + hours * 3600 + minutes * 60 + seconds))"
  return 0
}

# Prints seconds `${1}` as `Xd Yh Zm`, `Xh Ym` or `Xm Ys`. If `${2}` is
# `true`, omit seconds and use `<1m` below one minute.
format_remaining() {
  local seconds="${1}" is_short="${2:-false}" formatted

  if ((seconds >= 86400)); then
    formatted="$((seconds / 86400))d $((seconds % 86400 / 3600))h $((seconds % 3600 / 60))m"
  elif ((seconds >= 3600)); then
    formatted="$((seconds / 3600))h $((seconds % 3600 / 60))m"
  elif [[ "${is_short}" == false ]]; then
    formatted="$((seconds / 60))m $((seconds % 60))s"
  elif ((seconds >= 60)); then
    formatted="$((seconds / 60))m"
  else
    formatted="<1m"
  fi
  echo "${formatted}" || return 1
  return 0
}

# Prints epoch `${1}` using date format `${2}`. Tries BSD date before GNU date.
format_epoch() {
  date -j -r "${1}" "${2}" 2> /dev/null || date -d "@${1}" "${2}"
  return "${?}"
}

# Splits display options from positional arguments in `${@}`.
# Globals:
#   display_flags (set to `-i` or `-i -d`) and positional_args (set to operands).
# Returns:
#   1 for an unknown option, with the diagnostic and synopsis on stderr.
split_display_flag() {
  local argument
  local -a positionals=()

  display_flags="-i"
  positional_args=()
  for argument in "${@}"; do
    case "${argument}" in
      -d | --display) display_flags="-i -d" ;;
      -*)
        report_bad_arguments "Unknown option: ${argument}."
        return 1
        ;;
      *) positionals+=("${argument}") ;;
    esac
  done
  if ((${#positionals[@]} > 0)); then
    positional_args=("${positionals[@]}")
  fi
  return 0
}

# Starts a timed session with the duration and optional flags in `${@}`.
# Reads `display_flags` and `positional_args` after option parsing.
# Prints the session on stdout or an error on stderr.
command_start() {
  local duration seconds flags now argument is_idle_required=false
  local -a arguments=()

  for argument in "${@}"; do
    if [[ "${argument}" == --if-idle ]]; then
      is_idle_required=true
    else
      arguments+=("${argument}")
    fi
  done
  split_display_flag "${arguments[@]}" || return 1
  duration="${positional_args[*]:-}"
  if ! seconds="$(parse_duration "${duration}")"; then
    report_bad_arguments "Duration must look like 30s, 1h30m or '2d 3h 45m'."
    return 1
  fi
  flags="${display_flags}"

  now="$(date +%s)"
  launch timed "$((now + seconds))" "${flags}" "" "" "${is_idle_required}"
  echo "Lumos started: ${duration} (${flags})" || return 1
  return 0
}

# Adds or removes time on the active timed session, keeping its flags.
# `${@}` is a duration with an optional sign: `+30m` or `30m` adds, `-1h 30m`
# removes. A zero adjustment (`0m`) is skipped with a notice. A result of zero
# or less is an error, so a typo cannot end the session.
# Reads `session_kind`, `session_generation`, `session_value` and `session_flags`.
# Prints the adjustment on stdout or a diagnostic on stderr and returns 1.
command_adjust() {
  local argument="${*}" sign="+" seconds expiry flags remaining
  local expected_session_fingerprint

  case "${argument:0:1}" in
    + | -)
      sign="${argument:0:1}"
      argument="${argument:1}"
      ;;
  esac
  case "${argument}" in
    0s | 0m | 0h | 0d)
      echo "Lumos unchanged: the adjustment is zero."
      return 0
      ;;
  esac
  if ! seconds="$(parse_duration "${argument}")"; then
    report_bad_arguments "Adjustment must look like +30m, '-1h 30m' or 2d."
    return 1
  fi
  if ! read_session || [[ "${session_kind}" != "timed" ]]; then
    print_error "There is no active timed session to adjust."
    return 1
  fi
  expected_session_fingerprint="${session_generation}"
  if [[ "${sign}" == "-" ]]; then
    seconds=$((0 - seconds))
  fi
  expiry=$((session_value + seconds))
  flags="${session_flags}"
  remaining=$((expiry - $(date +%s)))
  if ((remaining <= 0)); then
    print_error "That would end the session. Use \`lumos stop\` instead."
    return 1
  fi

  launch timed "${expiry}" "${flags}" "" "${expected_session_fingerprint}"
  echo "Lumos adjusted: ${sign}${argument}," \
    "$(format_remaining "${remaining}") remaining (${flags})" || return 1
  return 0
}

# Stays awake while the PID in `${@}` runs, with an optional display flag.
# Reads `display_flags` and `positional_args` after option parsing.
# Prints the watched PID on stdout or a diagnostic on stderr and returns 1.
command_watch() {
  local pid flags pid_pattern='^[1-9][0-9]{0,9}$'

  split_display_flag "${@}" || return 1
  if ((${#positional_args[@]} > 1)); then
    report_bad_arguments "Unknown option: ${positional_args[1]}."
    return 1
  fi
  pid="${positional_args[0]:-}"
  if ! [[ "${pid}" =~ ${pid_pattern} ]] || ! ps -p "${pid}" > /dev/null 2>&1; then
    report_bad_arguments "PID must belong to a running process."
    return 1
  fi
  flags="${display_flags}"

  launch watch "${pid}" "${flags}"
  echo "Lumos watching PID ${pid} (${flags})" || return 1
  return 0
}

# Runs `${@}` after `--` (optional `-d|--display` before it) as a `run` session:
# `caffeinate -w` watches this shell, so the session ends with it, however it
# ends. Refuses to replace an active session. Returns the command's status.
command_run() {
  local flags="-i" unknown_option=""

  while [[ "${#}" -gt 0 && "${1}" != "--" ]]; do
    case "${1}" in
      -d | --display) flags="-i -d" ;;
      *) unknown_option="${unknown_option:-${1}}" ;;
    esac
    shift
  done
  if ((${#} < 2)); then
    report_bad_arguments "Run needs a command after --."
    return 1
  fi
  if [[ -n "${unknown_option}" ]]; then
    report_bad_arguments "Unknown option: ${unknown_option}."
    return 1
  fi
  shift

  (launch run "${$}" "${flags}")
  # `command` skips shell functions, so `run -- usage` runs the real `usage`.
  command -- "${@}" || return "${?}"
  return 0
}

# Stops the active session and prints the result to stdout.
# Reads and updates `session_end_reason`. Returns 1 on a lock or state error
# and reports it to stderr.
command_stop() {
  local file message="Lumos inactive"

  file="$(state_file)"
  if [[ -d "${file%/*}" ]]; then
    if ! acquire_lock; then
      print_error "Cannot acquire the session lock."
      return 1
    fi
    read_session || true
    if [[ "${session_end_reason}" == replaced ]]; then
      message="Lumos stopped"
      session_end_reason=stopped
    fi
    if ! retire_session "${session_end_reason}"; then
      release_lock
      print_error "Cannot write the session state."
      return 1
    fi
    release_lock
  fi
  echo "${message}" || return 1
  return 0
}

# Shows the session on stdout. Pass `--short` as `${1}` for compact output.
# Reads the session fields populated by `read_session`. Reports invalid
# arguments to stderr and returns 1.
command_status() {
  local is_short=false activity remaining deadline today

  if [[ "${1:-}" == "--short" && "${#}" -eq 1 ]]; then
    is_short=true
  elif ((${#} > 0)); then
    report_bad_arguments "The status command takes only the --short option."
    return 1
  fi
  if ! read_session; then
    if [[ "${is_short}" == true ]]; then
      return 0
    elif [[ "${session_end_reason}" == expired && "${is_session_assertion_owned}" == true ]]; then
      echo "Lumos expired, but caffeinate is still running. Run \`lumos stop\`."
    else
      echo "Lumos inactive"
    fi
    return 0
  fi

  case "${session_kind}:${is_short}" in
    timed:*)
      remaining=$((session_value - session_now))
      activity="$(format_remaining "${remaining}" "${is_short}")"
      if ((remaining > 1800)) \
        && deadline="$(format_epoch "${session_value}" '+%Y %d.%m %H:%M')" \
        && today="$(format_epoch "${session_now}" '+%Y %d.%m')"; then
        if [[ "${deadline% *}" == "${today}" ]]; then
          activity+=" (${deadline##* })"
        else
          activity+=" (${deadline#* })"
        fi
      fi
      if [[ "${is_short}" == false ]]; then
        activity+=" remaining"
      fi
      ;;
    *:true) activity="${session_kind:0:1}-${session_value}" ;;
    watch:*) activity="watching PID ${session_value}" ;;
    run:*) activity="running a command" ;;
  esac
  if [[ "${is_short}" == true ]]; then
    echo "${activity}" || return 1
  else
    echo "Lumos active: ${activity} (PID ${session_pid}, ${session_flags})" || return 1
  fi
  return 0
}

# Stays awake with `-i` for the duration `${@}` (`12h` by default), then dims
# the lights. The duration is validated first and `launch` runs before the
# dimming, so a slow dimming script never delays the session and a failed
# `launch` never dims.
# Prints the bedtime result on stdout or a diagnostic on stderr for an invalid
# duration and returns 1.
command_bedtime() {
  local duration="${*-12h}" seconds now

  if ! seconds="$(parse_duration "${duration}")"; then
    report_bad_arguments "Duration must look like 30s, 1h30m or '2d 3h 45m'."
    return 1
  fi
  now="$(date +%s)"
  launch timed "$((now + seconds))" "-i" bedtime
  echo "Bedtime mode on: awake ${duration} (-i)" || return 1
  return 0
}

# Dispatches `${1}` (default `help`) with the remaining arguments.
# Returns the command's status, or 1 for invalid arguments with a diagnostic
# and synopsis on stderr.
main() {
  local subcommand="${1:-help}"

  if ((${#} > 0)); then
    shift
  fi
  case "${subcommand}" in
    -h | --help) subcommand="help" ;;
  esac
  case "${subcommand}" in
    start) command_start "${@}" ;;
    adjust) command_adjust "${@}" ;;
    watch) command_watch "${@}" ;;
    run) command_run "${@}" ;;
    bedtime) command_bedtime "${@}" ;;
    status) command_status "${@}" ;;
    stop | help)
      if ((${#} > 0)); then
        report_bad_arguments "The ${subcommand} command takes no arguments."
        return 1
      fi
      "command_${subcommand}"
      ;;
    *)
      report_bad_arguments "Unknown command: ${subcommand}."
      return 1
      ;;
  esac
  return "${?}"
}
