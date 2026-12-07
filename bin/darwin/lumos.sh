#!/usr/bin/env bash
# shellcheck shell=bash

# Keeps the Mac awake: a stateful wrapper around `caffeinate` (Bash 3.2 safe).
# State is one line, `pid kind value flags`, in the file of `state_file`.

# Prints the one-line synopsis to STDOUT.
usage() {
  echo "Usage: lumos {start|adjust|watch|run|stop|status|bedtime|help} [args]"
}

# Prints the full help text to STDOUT.
command_help() {
  cat << 'EOF'
Usage: lumos <command> [options]

  lumos start [-d|--display] <duration>     Start a timed session.
  lumos adjust <+|-duration>                Add or remove time (timed sessions).
  lumos watch [-d|--display] <pid>          Stay awake while <pid> is running.
  lumos run [-d|--display] -- <command...>  Stay awake while <command> runs.
  lumos stop                                Stop the session.
  lumos status [--short]                    Show the session (--short: compact).
  lumos bedtime [duration]                  Dim the lights, stay awake (12h).
  lumos help                                Show this help.

Durations: 30s, 15m, 1h30m, '2d 3h 45m'. Use each unit at most once in
d, h, m, s order. Timed status shows the local expiry above 30m remaining.
`-d` also keeps the display on. `stop` does not restore brightness. `run` fails
while a session is active. `-i` does not block clamshell sleep on battery
(`caffeinate -s` needs AC power).
EOF
}

# Prints `lumos: ` and the message `${1}` to STDERR.
print_error() {
  printf 'lumos: %s\n' "${1}" >&2
}

# Prints the message `${1}` and the synopsis to STDERR.
report_bad_arguments() {
  print_error "${1}"
  usage >&2
}

# Prints the state file path, under `${XDG_STATE_HOME}` or `~/.local/state`.
state_file() {
  printf '%s\n' "${XDG_STATE_HOME:-${HOME}/.local/state}/lumos/session"
}

# Prints the seconds in `${1}`, a duration like `30s`, `1h30m` or `2d 3h 45m`.
# Returns 1 for invalid durations.
parse_duration() {
  local duration_text="${1:-}" amount='[1-9][0-9]{0,5}' gap='[[:blank:]]*'
  local days hours minutes seconds
  local duration_pattern="^(${amount}d)?(${gap}${amount}h)?(${gap}${amount}m)?(${gap}${amount}s)?$"

  if ! [[ ${duration_text} == [1-9]* && ${duration_text} =~ ${duration_pattern} ]]; then
    return 1
  fi
  days="${BASH_REMATCH[1]%d}"
  hours="${BASH_REMATCH[2]%h}"
  minutes="${BASH_REMATCH[3]%m}"
  seconds="${BASH_REMATCH[4]%s}"
  echo $((days * 86400 + hours * 3600 + minutes * 60 + seconds))
  return 0
}

# Prints seconds `${1}` as `Xd Yh Zm`, `Xh Ym` or `Xm Ys`. If `${2}` is
# `true`, omit seconds and use `<1m` below one minute.
format_remaining() {
  local seconds="${1}" short="${2:-false}"

  if ((seconds >= 86400)); then
    echo "$((seconds / 86400))d $((seconds % 86400 / 3600))h $((seconds % 3600 / 60))m"
  elif ((seconds >= 3600)); then
    echo "$((seconds / 3600))h $((seconds % 3600 / 60))m"
  elif [[ "${short}" == false ]]; then
    echo "$((seconds / 60))m $((seconds % 60))s"
  elif ((seconds >= 60)); then
    echo "$((seconds / 60))m"
  else
    echo "<1m"
  fi
}

# Formats epoch `${1}` using date format `${2}`.
format_epoch() {
  date -j -r "${1}" "${2}" 2> /dev/null || date -d "@${1}" "${2}"
}

# Sets `display_flags` to `-i` or `-i -d` and `positional_args` to the other
# words in `${@}`. Returns `1` on any other option.
split_display_flag() {
  local argument
  local -a positionals=()

  display_flags="-i"
  positional_args=()
  for argument in "$@"; do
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

# The name `caffeinate` runs under (`exec -a`), so only lumos sessions match.
CAFFEINATE_PROCESS_NAME="lumos-caffeinate"

# Reads the live session into `session_pid`, `session_kind`, `session_value` and
# `session_flags`, with the current epoch in `session_now`. Call only inside
# `if`: the return status (`0` active, `1` not) is the answer.
# Not live: no state, malformed state, a dead or foreign process, or an expired
# timed session (also sets `session_expired` to `true`: the `caffeinate -t`
# timer pauses in sleep, so it can outlive it). A `bash ...lumos.sh` process is
# the new `caffeinate` between `fork` and `exec`.
read_session() {
  local file process_command state_number_pattern='^[1-9][0-9]{0,11}$'
  local kind_pattern='^(timed|watch|run)$'

  session_expired=false
  file="$(state_file)"
  if [[ ! -f "${file}" ]]; then
    return 1
  fi

  session_pid="" session_kind="" session_value="" session_flags=""
  read -r session_pid session_kind session_value session_flags \
    < "${file}" || true
  if ! [[ ${session_pid} =~ ${state_number_pattern}
    && ${session_value} =~ ${state_number_pattern} ]] \
    || ! [[ ${session_kind} =~ ${kind_pattern} ]] \
    || [[ "${session_flags}" != "-i" && "${session_flags}" != "-i -d" ]]; then
    return 1
  fi

  process_command="$(ps -p "${session_pid}" -o command= 2> /dev/null || true)"
  case "${process_command}" in
    "${CAFFEINATE_PROCESS_NAME}"\ * | *bash\ *lumos.sh*) ;;
    *) return 1 ;;
  esac

  session_now="$(date +%s)"
  if [[ "${session_kind}" == "timed" ]] && ((session_value <= session_now)); then
    session_expired=true
    return 1
  fi
  return 0
}

# Like `read_session`, but also repairs: removes stale state and terminates an
# expired session. Call only inside `if`.
load_session() {
  local file

  if read_session; then
    return 0
  fi
  if [[ "${session_expired}" == true ]]; then
    kill -TERM "${session_pid}" 2> /dev/null || true
  fi
  file="$(state_file)"
  if [[ -f "${file}" ]]; then
    rm -f "${file}"
  fi
  return 1
}

# Starts `caffeinate "$@"` in the background as `${CAFFEINATE_PROCESS_NAME}`,
# ignoring hangup like `nohup` does. The PID is in `$!`.
start_caffeinate() {
  (
    trap '' HUP
    exec -a "${CAFFEINATE_PROCESS_NAME}" caffeinate "$@"
  ) > /dev/null 2>&1 &
}

# Takes the `mkdir` lock `$(state_file).lock`, so `launch` and `command_stop`
# run one at a time. Retries `${LUMOS_LOCK_ATTEMPTS:-20}` times 0.1 seconds
# apart, then steals the lock as stale.
# NOTE: A holder killed inside the lock (even by Ctrl-C) leaves it stale, so
# the next call pauses about 2 seconds. Two waiters stealing at once can both
# enter. `command_adjust` reads outside the lock, so it can still race.
acquire_lock() {
  local lock attempt=0 attempts="${LUMOS_LOCK_ATTEMPTS:-20}"
  lock="$(state_file).lock"
  [[ ${attempts} =~ ^(0|[1-9][0-9]{0,3})$ ]] || attempts=20
  while ! mkdir "${lock}" 2> /dev/null; do
    if ((attempt >= attempts)); then
      mkdir "${lock}" 2> /dev/null || true
      return 0
    fi
    attempt=$((attempt + 1))
    sleep 0.1
  done
}

# Drops the lock of `acquire_lock`.
release_lock() {
  rmdir "$(state_file).lock" 2> /dev/null || true
}

# Starts a new `caffeinate`, records it, then terminates the previous one, all
# under the lock. Callers must keep errexit active (no `||`/`if` context).
# `umask 077` is here, not in the main guard: `command_run` calls `launch` in a
# subshell so its command keeps the umask.
# Arguments:
#   ${1}: Kind, `timed`, `watch` or `run`.
#   ${2}: Expiry epoch (`timed`) or watched PID (`watch`, `run`).
#   ${3}: Flags, `-i` or `-i -d`.
# Returns:
#   `1` if the state cannot be written (the new `caffeinate` is terminated), or
#   for a `run` while a session is active (nothing is replaced).
launch() {
  umask 077
  local new_kind="${1}" new_value="${2}" new_flags="${3}" previous_pid=""
  local new_pid now file
  now="$(date +%s)"
  file="$(state_file)"

  if [[ "${new_kind}" == "timed" ]] && ((new_value <= now)); then
    print_error "The session would end immediately."
    return 1
  fi
  if ! mkdir -p "$(dirname "${file}")"; then
    print_error "Cannot create the state directory."
    return 1
  fi
  acquire_lock
  if load_session; then
    previous_pid="${session_pid}"
    if [[ "${new_kind}" == "run" ]]; then
      release_lock
      print_error "A session is already active. Run \`lumos stop\` first."
      return 1
    fi
  fi
  if [[ "${new_kind}" == "timed" ]]; then
    # shellcheck disable=SC2086  # Flags are intentionally split.
    start_caffeinate ${new_flags} -t $((new_value - now))
  else
    # shellcheck disable=SC2086  # Flags are intentionally split.
    start_caffeinate ${new_flags} -w "${new_value}"
  fi
  new_pid=$!
  if ! printf '%s %s %s %s\n' "${new_pid}" "${new_kind}" "${new_value}" \
    "${new_flags}" > "${file}.$$" || ! mv "${file}.$$" "${file}"; then
    kill -TERM "${new_pid}" 2> /dev/null || true
    release_lock
    print_error "Cannot write the session state."
    return 1
  fi
  if [[ -n "${previous_pid}" ]]; then
    kill -TERM "${previous_pid}" 2> /dev/null || true
  fi
  release_lock
}

# Dims the display and the keyboard; edit to taste. Failures are ignored so
# dimming never blocks the session. Restore manually with each `toggle`.
bedtime_start() {
  "${HOME}/dotfiles/bin/darwin/display_light.sh" set 0 || :
  "${HOME}/dotfiles/bin/darwin/keyboard_light.sh" set 0 || :
}

# Starts a timed session (duration, optional `-d|--display`).
command_start() {
  local duration seconds flags now

  split_display_flag "$@" || return 1
  duration="${positional_args[*]:-}"
  if ! seconds="$(parse_duration "${duration}")"; then
    report_bad_arguments "Duration must look like 30s, 1h30m or '2d 3h 45m'."
    return 1
  fi
  flags="${display_flags}"

  now="$(date +%s)"
  launch timed $((now + seconds)) "${flags}"
  echo "Lumos started: ${duration} (${flags})"
}

# Adds or removes time on the active timed session, keeping its flags.
# `${@}` is a duration with an optional sign: `+30m` or `30m` adds, `-1h 30m`
# removes. A zero adjustment (`0m`) is skipped with a notice. A result of zero
# or less is an error, so a typo cannot end the session.
command_adjust() {
  local argument="$*" sign="+" seconds expiry flags remaining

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
  if ! load_session || [[ "${session_kind}" != "timed" ]]; then
    print_error "There is no active timed session to adjust."
    return 1
  fi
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

  launch timed "${expiry}" "${flags}"
  echo "Lumos adjusted: ${sign}${argument}," \
    "$(format_remaining "${remaining}") remaining (${flags})"
}

# Stays awake while a PID runs (optional `-d|--display`).
command_watch() {
  local pid flags pid_pattern='^[1-9][0-9]{0,9}$'

  split_display_flag "$@" || return 1
  if [[ ${#positional_args[@]} -gt 1 ]]; then
    report_bad_arguments "Unknown option: ${positional_args[1]}."
    return 1
  fi
  pid="${positional_args[0]:-}"
  if ! [[ ${pid} =~ ${pid_pattern} ]] || ! ps -p "${pid}" > /dev/null 2>&1; then
    report_bad_arguments "PID must belong to a running process."
    return 1
  fi
  flags="${display_flags}"

  launch watch "${pid}" "${flags}"
  echo "Lumos watching PID ${pid} (${flags})"
}

# Runs `${@}` after `--` (optional `-d|--display` before it) as a `run` session:
# `caffeinate -w` watches this shell, so the session ends with it, however it
# ends. Refuses to replace an active session. Returns the command's status.
command_run() {
  local flags="-i" unknown_option=""

  while [[ $# -gt 0 && "${1}" != "--" ]]; do
    case "${1}" in
      -d | --display) flags="-i -d" ;;
      *) unknown_option="${unknown_option:-${1}}" ;;
    esac
    shift
  done
  if [[ $# -lt 2 ]]; then
    report_bad_arguments "Run needs a command after --."
    return 1
  fi
  if [[ -n "${unknown_option}" ]]; then
    report_bad_arguments "Unknown option: ${unknown_option}."
    return 1
  fi
  shift

  (launch run "$$" "${flags}")
  # `command` skips shell functions, so `run -- usage` runs the real `usage`.
  command -- "${@}" || return "$?"
}

# Stops the active session and prints the result. Brightness is untouched.
command_stop() {
  local file message="Lumos inactive"

  file="$(state_file)"
  if [[ -d "${file%/*}" ]]; then
    acquire_lock
    if load_session; then
      kill -TERM "${session_pid}" 2> /dev/null || true
      rm -f "${file}"
      message="Lumos stopped"
    fi
    release_lock
  fi
  echo "${message}"
}

# Shows the session; `--short` prints only the compact form.
command_status() {
  local short=false activity remaining deadline today

  if [[ "${1:-}" == "--short" && $# -eq 1 ]]; then
    short=true
  elif [[ $# -gt 0 ]]; then
    report_bad_arguments "The status command takes only the --short option."
    return 1
  fi
  if ! read_session; then
    if [[ "${short}" == true ]]; then
      return 0
    elif [[ "${session_expired}" == true ]]; then
      echo "Lumos expired, but caffeinate is still running. Run \`lumos stop\`."
    else
      echo "Lumos inactive"
    fi
    return 0
  fi

  case "${session_kind}:${short}" in
    timed:*)
      remaining=$((session_value - session_now))
      activity="$(format_remaining "${remaining}" "${short}")"
      if ((remaining > 1800)) \
        && deadline="$(format_epoch "${session_value}" '+%Y %d.%m %H:%M')" \
        && today="$(format_epoch "${session_now}" '+%Y %d.%m')"; then
        if [[ "${deadline% *}" == "${today}" ]]; then
          activity+=" (${deadline##* })"
        else
          activity+=" (${deadline#* })"
        fi
      fi
      if [[ "${short}" == false ]]; then
        activity+=" remaining"
      fi
      ;;
    *:true) activity="${session_kind:0:1}-${session_value}" ;;
    watch:*) activity="watching PID ${session_value}" ;;
    run:*) activity="running a command" ;;
  esac
  if [[ "${short}" == true ]]; then
    echo "${activity}"
  else
    echo "Lumos active: ${activity} (PID ${session_pid}, ${session_flags})"
  fi
}

# Stays awake with `-i` for the duration `${@}` (`12h` by default), then dims
# the lights. The duration is validated first and `launch` runs before the
# dimming, so a slow dimming script never delays the session and a failed
# `launch` never dims.
command_bedtime() {
  local duration="${*-12h}" seconds now

  if ! seconds="$(parse_duration "${duration}")"; then
    report_bad_arguments "Duration must look like 30s, 1h30m or '2d 3h 45m'."
    return 1
  fi
  now="$(date +%s)"
  launch timed $((now + seconds)) "-i"
  bedtime_start
  echo "Bedtime mode on: awake ${duration} (-i)"
}

# Dispatches `${1}` (default `help`) to its `command_*` function.
main() {
  local subcommand="${1:-help}"

  if [[ $# -gt 0 ]]; then
    shift
  fi
  case "${subcommand}" in
    -h | --help) subcommand="help" ;;
  esac
  case "${subcommand}" in
    start) command_start "$@" ;;
    adjust) command_adjust "$@" ;;
    watch) command_watch "$@" ;;
    run) command_run "$@" ;;
    bedtime) command_bedtime "$@" ;;
    status) command_status "$@" ;;
    stop | help)
      if [[ $# -gt 0 ]]; then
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
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  set -euo pipefail
  main "$@"
fi
