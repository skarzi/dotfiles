#!/usr/bin/env bash
# shellcheck shell=bash

# Keeps the Mac awake: a stateful wrapper around `caffeinate` (Bash 5.3+).
# State contains `pid kind value flags` on the first line and the owning
# command on the second line.

if ((BASH_VERSINFO[0] < 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] < 3))); then
  printf 'lumos: Bash 5.3 or newer is required.\n' >&2
  exit 1
fi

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
`-d` also keeps the display on. Bedtime restores saved brightness levels
that are still dimmed and re-enables automatic brightness if it disabled it.
If cleanup is interrupted, the next stop or replacement retries it.
`run` fails while a session is active. `-i` does not block clamshell sleep on
battery (`caffeinate -s` needs AC power).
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

# Prints the bedtime brightness snapshot path.
bedtime_snapshot_file() {
  printf '%s.bedtime\n' "$(state_file)"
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

# Recognizes our assertion, including the Bash process just before exec.
owns_assertion() {
  [[ "${1}" != "$$" ]] || return 1
  case "$(ps -p "${1}" -o command= 2> /dev/null || true)" in
    "${CAFFEINATE_PROCESS_NAME}"\ * | *bash\ *lumos.sh*) return 0 ;;
  esac
  return 1
}

# Reads session fields, end reason and whether the assertion still belongs to
# Lumos. Returns success for an active session. The caffeinate timer can outlive
# its wall-clock deadline, and a launching Bash process can precede its exec.
read_session() {
  local file stored_command number='[1-9][0-9]{0,11}'
  local -a record=()

  session_end_reason=exited session_owns_assertion=false session_command=""
  session_pid="" session_kind="" session_value="" session_flags="" session_generation=""
  file="$(state_file)"
  if [[ -L "${file}" || ! -f "${file}" ]]; then
    return 1
  fi

  mapfile -t record < "${file}" || return 1
  ((${#record[@]} == 2)) || return 1
  read -r session_pid session_kind session_value session_flags <<< "${record[0]}"
  stored_command="${record[1]}"
  if ! [[ ${session_pid} =~ ^${number}$ && ${session_value} =~ ^${number}$ && ${session_kind} =~ ^(timed|watch|run)$ ]] \
    || ! [[ ${stored_command} =~ ^[a-z][a-z0-9_]*$ ]] \
    || [[ "${stored_command}" == bedtime && "${session_kind}" != timed ]] \
    || [[ "${session_flags}" != "-i" && "${session_flags}" != "-i -d" ]]; then
    session_pid=""
    return 1
  fi
  session_command="${stored_command}"

  session_generation="${session_pid} ${session_kind} ${session_value} ${session_flags} ${session_command}"
  if owns_assertion "${session_pid}"; then session_owns_assertion=true; fi

  session_now="$(date +%s)"
  if [[ "${session_kind}" == "timed" ]] && ((session_value <= session_now)); then
    session_end_reason=expired
    return 1
  fi
  [[ "${session_owns_assertion}" == true ]] || return 1
  session_end_reason=replaced
  return 0
}

# Invokes the optional hook for validated command ${1} and internal event ${2}.
# Hooks run under lock and are best effort. A failure is not replayed.
# End hooks receive the reason, assertion PID, stored value and, for
# replacement, the successor command. Effects should be idempotent.
run_session_hook() {
  local hook="on_${1}_${2}"
  shift 2
  if declare -F "${hook}" > /dev/null; then
    "${hook}" "$@"
  fi
}

# Atomically publishes the supplied lines to private state file ${1}.
write_private_state() (
  local file="${1}"
  local temp="${file}.$$"
  shift
  umask 077
  set -o noclobber
  [[ ! -L "${file}" && (! -e "${file}" || -f "${file}") && ! -L "${temp}" && ! -e "${temp}" ]] || return 1
  exec 3> "${temp}" || return 1
  if printf '%s\n' "$@" >&3 && mv "${temp}" "${file}"; then return 0; fi
  rm -f "${temp}"
  return 1
)

# Signals PID ${1} only if it is still our assertion and is neither this shell
# nor protected PID ${2}.
terminate_assertion() {
  local pid="${1}"
  [[ -n "${pid}" && "${pid}" != "${BASHPID}" && "${pid}" != "${2}" ]] && owns_assertion "${pid}" || return 1
  kill -TERM "${pid}" 2> /dev/null || true
}

# Retires a validated session under lock, then attempts its end hook.
retire_session() {
  local reason="${1}" owner="${session_command}" pid="${session_pid}" value="${session_value}"
  if [[ -n "${pid}" ]]; then
    if { [[ "${reason}" != exited ]] && terminate_assertion "${pid}" ""; } || ! command kill -0 "${pid}" 2> /dev/null; then
      rm -f "$(state_file)" || return 1
    fi
    run_session_hook "${owner}" end "${reason}" "${pid}" "${value}" || true
  fi
  recover_orphaned_bedtime "${reason}" "${owner}" "${pid}" "${value}"
}

# Starts `caffeinate "$@"` in the background as `${CAFFEINATE_PROCESS_NAME}`,
# ignoring hangup like `nohup` does. The PID is in `$!`.
start_caffeinate() {
  (
    trap '' HUP
    exec 200>&-
    exec -a "${CAFFEINATE_PROCESS_NAME}" caffeinate "$@"
  ) > /dev/null 2>&1 &
}

# Takes a Perl flock with mode ${2} on descriptor ${1}.
flock_descriptor() {
  /usr/bin/perl -e '
    open(my $lock, "<&=" . $ARGV[0]) or exit 1;
    exit(flock($lock, $ARGV[1]) ? 0 : 1);
  ' "$@"
}

# Synchronous setters inherit the session lock, so cleanup cannot overtake
# a surviving setter after this shell is killed. Detached children close it.
acquire_lock() {
  local file
  file="$(state_file).flock"
  exec 200>> "${file}" || return 1
  flock_descriptor 200 2 && return 0
  release_lock
  return 1
}

# Drops the lock of `acquire_lock`.
release_lock() {
  exec 200>&-
}

# The light tools print decimals in [0, 1]. Keep nonzero levels distinct from off.
valid_bedtime_level() {
  [[ "${1}" =~ ^(0|0?\.[0-9]+|1(\.0+)?)$ ]]
}

read_bedtime_level() {
  local level
  level="$("${HOME}/dotfiles/bin/darwin/${1}_light.sh" get)" && valid_bedtime_level "${level}" || return 1
  printf '%s\n' "${level}"
}

# Returns 1 for an absent snapshot and 2 for an unreadable or damaged one.
read_bedtime_snapshot() {
  local file
  if file="$(bedtime_snapshot_file)"; then
    [[ -e "${file}" || -L "${file}" ]] || return 1
    if [[ ! -L "${file}" && -f "${file}" && -r "${file}" ]] && read_bedtime_snapshot_fields "${file}"; then return 0; fi
  fi
  if [[ "${1:-}" != quiet ]]; then
    print_error "Could not read the bedtime brightness snapshot; brightness was left unchanged."
  fi
  return 2
}

# Parse scratch fields and publish them only after a complete, NUL-free read.
read_bedtime_snapshot_fields() {
  local pid deadline auto display keyboard extra checkpoint restored=0
  local pending="" completed="" torn=false number='[1-9][0-9]{0,11}'
  local snapshot end_marker=$'\001' reached_end=false
  # With the session lock held during mutations, capture one complete read.
  # The final marker preserves the difference between EOF and a newline.
  snapshot="$(/usr/bin/perl -e '
    my $snapshot = "";
    my $length;
    while ($length = sysread(STDIN, my $chunk, 8192)) {
      exit 1 if $chunk =~ /[\x00\x01]/;
      $snapshot .= $chunk;
    }
    exit 1 unless defined $length;
    print $snapshot, chr(1);
  ' 2> /dev/null < "${1}")" || return 1
  {
    read -r pid deadline auto display keyboard extra || return 1
    [[ ${pid} =~ ^${number}$ && -z "${extra}" ]] || return 1
    [[ ${deadline} =~ ^${number}$ && ${auto} =~ ^(enabled|disabled|-)$ ]] || return 1
    [[ "${display}" == - ]] || valid_bedtime_level "${display}" || return 1
    [[ "${keyboard}" == - ]] || valid_bedtime_level "${keyboard}" || return 1
    if [[ "${keyboard}" != - ]]; then pending+="1"; fi
    if [[ "${display}" != - ]]; then pending+="2"; fi
    if [[ "${auto}" == enabled ]]; then pending+="3"; fi
    while IFS= read -r checkpoint; do
      if [[ "${checkpoint}" == *"${end_marker}" ]]; then
        checkpoint="${checkpoint%"${end_marker}"}"
        reached_end=true
        if [[ -z "${checkpoint}" ]]; then break; fi
        torn=true
      fi
      [[ -n "${checkpoint}" ]] || continue
      [[ "${checkpoint}" =~ ^[123]$ ]] || return 1
      [[ "${checkpoint}" != "${restored}" ]] || continue
      [[ "${checkpoint}" == "${pending:0:1}" ]] || return 1
      restored="${checkpoint}"
      completed+="${completed:+$'\n'}${checkpoint}"
      pending="${pending:1}"
    done
  } 2> /dev/null <<< "${snapshot}" || return 1
  [[ "${reached_end}" == true ]] || return 1
  bedtime_pid="${pid}" bedtime_deadline="${deadline}" bedtime_auto="${auto}"
  bedtime_display="${display}" bedtime_keyboard="${keyboard}" bedtime_restored="${restored}"
  bedtime_completed="${completed}" bedtime_torn="${torn}"
}

brightness_owned_by() {
  [[ -n "${1}" && "${bedtime_pid} ${bedtime_deadline}" == "${1} ${2}" ]]
}

# Retries bedtime cleanup when its owner is gone. With cutoff ${5}, only
# snapshots with a known deadline at or before that time can be recovered.
recover_orphaned_bedtime() {
  read_bedtime_snapshot || return 0
  if [[ -n "${5:-}" && "${bedtime_deadline}" -gt "${5}" ]]; then return 0; fi
  if [[ "${2}" != bedtime ]] || ! brightness_owned_by "${3}" "${4}"; then
    if (read_session && [[ "${session_command}" == bedtime ]]); then return 0; fi
    on_bedtime_end "${1}" "${bedtime_pid}" "${bedtime_deadline}" || true
  fi
}

# Publishes a private snapshot before any changes. Transfer preserves the
# saved readings and can carry over the completed checkpoint prefix.
write_bedtime_snapshot() {
  write_private_state "$(bedtime_snapshot_file)" "${1} ${2} ${3} ${4} ${5}" ${6:+"${6}"}
}

restore_bedtime_level() {
  local current zero='^(0|0?\.0+)$'
  if [[ "${2}" =~ ${zero} ]]; then return 0; fi
  if ! current="$(read_bedtime_level "${1}")"; then
    print_error "Could not read the ${1} brightness for restoration."
    return 1
  fi
  if [[ "${current}" =~ ${zero} ]] \
    && ! "${HOME}/dotfiles/bin/darwin/${1}_light.sh" set "${2}"; then
    print_error "Could not restore the ${1} brightness."
    return 1
  fi
}

# Appending under the session lock keeps the snapshot inode, and thus the
# retry worker's lock.
record_bedtime_restoration() {
  if ! printf '\n%s\n' "${1}" >&202; then
    print_error "Could not record bedtime brightness restoration."
    return 1
  fi
}

# Restores the owning generation in reverse order under the session lock.
restore_bedtime_snapshot() (
  read_bedtime_snapshot && brightness_owned_by "${1}" "${2:-}" || return 0
  # A live bedtime may have inherited the override before taking ownership.
  if (read_session && [[ "${session_command}" == bedtime ]]); then return 0; fi
  local file
  file="$(bedtime_snapshot_file)"
  [[ ! -L "${file}" && -f "${file}" ]] && exec 202>> "${file}" || return 1
  # A lone expected digit was written after its resource was resolved.
  if [[ "${bedtime_torn}" == true ]] && ! printf '\n' >&202; then
    print_error "Could not finish the bedtime brightness checkpoint."
    return 1
  fi
  if ((bedtime_restored < 1)) && [[ "${bedtime_keyboard}" != - ]]; then
    restore_bedtime_level keyboard "${bedtime_keyboard}" && record_bedtime_restoration 1 || return 1
  fi
  if ((bedtime_restored < 2)) && [[ "${bedtime_display}" != - ]]; then
    restore_bedtime_level display "${bedtime_display}" && record_bedtime_restoration 2 || return 1
  fi
  if ((bedtime_restored < 3)) && [[ "${bedtime_auto}" == enabled ]]; then
    if ! "${HOME}/dotfiles/bin/darwin/display_light.sh" auto enable; then
      print_error "Could not re-enable automatic brightness. Run \`display_light auto enable\`."
      return 1
    fi
    record_bedtime_restoration 3 || return 1
  fi
  if ! rm -f "${file}"; then
    print_error "Could not clear the bedtime brightness snapshot. Run \`lumos stop\`."
    return 1
  fi
)

# Restores the ending generation's override or arranges one retry per marker.
on_bedtime_end() {
  local expiry="${3:-}" marker
  restore_bedtime_snapshot "${2}" "${expiry}" && return 0
  marker="$(bedtime_snapshot_file)"
  # Ownership transfer replaces this inode, so each owner gets one retry job.
  [[ ! -L "${marker}" && -f "${marker}" ]] || return 1
  exec 201< "${marker}" || return 1
  if flock_descriptor 201 6; then
    (
      trap '' HUP
      exec 200>&-
      /usr/bin/logger -t lumos "Could not restore bedtime brightness; Lumos will retry." || true
      while [[ -f "${marker}" ]] && (exec 201>&- && sleep 30); do
        (acquire_lock && restore_bedtime_snapshot "${2}" "${expiry}") && exit 0
      done
    ) < /dev/null > /dev/null 2>&1 &
  fi
  exec 201>&-
}

# Watches the published generation until expiry, process exit or replacement.
start_session_end_worker() {
  local generation="${2} ${3} ${4} ${5:--i} ${1}"
  declare -F "on_${1}_end" > /dev/null || return 0
  (
    trap '' HUP
    exec 200>&-
    while :; do
      while read_session && [[ "${session_generation}" == "${generation}" ]]; do sleep 1; done
      acquire_lock || exit 0
      read_session || true
      [[ "${session_generation}" == "${generation}" ]] || exit 0
      if [[ "${session_end_reason}" != replaced ]]; then
        retire_session "${session_end_reason}"
        exit "$?"
      fi
      release_lock
    done
  ) < /dev/null > /dev/null 2>&1 &
}

# Starts a new `caffeinate`, records it, then terminates the previous one, all
# under the lock. Callers must keep errexit active (no `||`/`if` context).
# `umask 077` is here, not in the main guard: `command_run` calls `launch` in a
# subshell so its command keeps the umask.
# Arguments:
#   ${1}: Kind, `timed`, `watch` or `run`.
#   ${2}: Expiry epoch (`timed`) or watched PID (`watch`, `run`).
#   ${3}: Flags, `-i` or `-i -d`.
#   ${4}: Owning command (defaults to `start`, `watch` or `run` by kind).
#   ${5}: expected previous PID; rejects a raced session change when non-empty.
# Returns:
#   `1` if the state cannot be written (the new `caffeinate` is terminated), or
#   for a `run` while a session is active (nothing is replaced).
launch() {
  umask 077
  local new_kind="${1}" new_value="${2}" new_flags="${3}"
  local new_command="${4:-${new_kind/#timed/start}}" previous_pid=""
  local expected_previous_pid="${5:-}" new_pid now file
  local old_command old_pid old_value reason job_label job_pid new_job=""
  [[ "${new_command}" != bedtime || "${new_kind}" == timed ]] || return 1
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
  if ! acquire_lock; then
    print_error "Cannot acquire the session lock."
    return 1
  fi
  now="$(date +%s)"
  if [[ "${new_kind}" == "timed" ]] && ((new_value <= now)); then
    release_lock
    print_error "The session would end immediately."
    return 1
  fi
  read_session || true
  if [[ -f "${file}" && ! -L "${file}" && -z "${session_pid}" ]]; then
    recover_orphaned_bedtime expired "" "" "" "${now}"
    release_lock
    print_error "Cannot write the session state."
    return 1
  fi
  if [[ "${session_end_reason}" == replaced ]]; then
    previous_pid="${session_pid}"
    if [[ "${new_kind}" == "run" ]]; then
      release_lock
      print_error "A session is already active. Run \`lumos stop\` first."
      return 1
    fi
  fi
  old_command="${session_command}" old_pid="${session_pid}" old_value="${session_value}" reason="${session_end_reason}"
  if [[ -n "${expected_previous_pid}" ]]; then
    if [[ "${previous_pid}" != "${expected_previous_pid}" ]]; then
      release_lock
      print_error "The session changed. Retry the command."
      return 1
    fi
    new_command="${old_command}"
  fi
  if [[ "${new_kind}" == "timed" ]]; then
    # shellcheck disable=SC2086  # Flags are intentionally split.
    start_caffeinate ${new_flags} -t $((new_value - now))
  else
    # shellcheck disable=SC2086  # Flags are intentionally split.
    start_caffeinate ${new_flags} -w "${new_value}"
  fi
  new_pid=$!
  while read -r job_label job_pid _; do
    if [[ "${job_pid}" == "${new_pid}" && "${job_label}" =~ ^\[([0-9]+)\] ]]; then
      new_job="%${BASH_REMATCH[1]}"
      break
    fi
  done <<< "$(jobs -l)"
  if ! write_private_state "${file}" "${new_pid} ${new_kind} ${new_value} ${new_flags}" "${new_command}"; then
    if [[ -n "${new_job}" && "$(jobs -pr "${new_job}" 2> /dev/null)" == "${new_pid}" ]]; then
      kill -TERM "${new_job}" 2> /dev/null || true
    fi
    release_lock
    print_error "Cannot write the session state."
    return 1
  fi
  start_session_end_worker "${new_command}" "${new_pid}" "${new_kind}" "${new_value}" "${new_flags}" || true
  if [[ "${reason}" != exited ]]; then terminate_assertion "${old_pid}" "${new_pid}" || true; fi
  if [[ -n "${expected_previous_pid}" ]]; then
    run_session_hook "${new_command}" transfer "${new_pid}" "${new_value}" "${previous_pid}" "${old_value}" || true
  else
    if [[ -n "${old_pid}" ]]; then run_session_hook "${old_command}" end "${reason}" "${old_pid}" "${old_value}" "${new_command}" || true; fi
    run_session_hook "${new_command}" start "${new_pid}" "${new_value}" || true
  fi
  recover_orphaned_bedtime "${reason}" "${old_command}" "${old_pid}" "${old_value}"
  release_lock
}

# Transfers the original snapshot to a live bedtime. Adjustment keeps any
# restoration checkpoint. A fresh bedtime prepares to dim the lights again.
on_bedtime_transfer() {
  local completed=""
  read_bedtime_snapshot || return 0
  [[ -z "${3:-}" ]] || brightness_owned_by "${3}" "${4}" || return 0
  if [[ -n "${3:-}" ]]; then completed="${bedtime_completed}"; fi
  if [[ "${bedtime_pid} ${bedtime_deadline}" == "${1} ${2}" && "${bedtime_completed}" == "${completed}" ]]; then return 0; fi
  (read_session && [[ "${session_command} ${session_pid} ${session_value}" == "bedtime ${1} ${2}" ]]) || return 0
  if ! write_bedtime_snapshot "${1}" "${2}" "${bedtime_auto}" "${bedtime_display}" "${bedtime_keyboard}" "${completed}"; then
    print_error "Could not transfer bedtime brightness ownership; it will be restored."
    return 1
  fi
}

# Saves all available readings before changing a preference or level.
on_bedtime_start() {
  local display_light="${HOME}/dotfiles/bin/darwin/display_light.sh"
  if read_bedtime_snapshot; then
    on_bedtime_transfer "${1}" "${2}" || return 0
    read_bedtime_snapshot && brightness_owned_by "${1}" "${2}" && ((bedtime_restored == 0)) || return 0
  else
    [[ "$?" == 1 ]] || return 0
    if ! bedtime_auto="$("${display_light}" auto get)" || [[ ! "${bedtime_auto}" =~ ^(enabled|disabled)$ ]]; then
      print_error "Could not read automatic brightness; it was left unchanged."
      bedtime_auto=-
    fi
    if ! bedtime_display="$(read_bedtime_level display)"; then
      print_error "Could not read the display brightness; it was left unchanged."
      bedtime_display=-
    fi
    if ! bedtime_keyboard="$(read_bedtime_level keyboard)"; then
      print_error "Could not read the keyboard brightness; it was left unchanged."
      bedtime_keyboard=-
    fi
    if ! write_bedtime_snapshot "${1}" "${2}" "${bedtime_auto}" "${bedtime_display}" "${bedtime_keyboard}"; then
      print_error "Could not save the bedtime brightness snapshot; brightness was left unchanged."
      return 0
    fi
  fi
  if [[ "${bedtime_auto}" == enabled ]] && ! "${display_light}" auto disable; then
    print_error "Could not confirm automatic brightness was disabled; cleanup will still re-enable it."
  fi
  if [[ "${bedtime_display}" != - ]] && ! "${display_light}" set 0; then
    print_error "Could not dim the display."
  fi
  if [[ "${bedtime_keyboard}" != - ]] && ! "${HOME}/dotfiles/bin/darwin/keyboard_light.sh" set 0; then
    print_error "Could not dim the keyboard."
  fi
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
  local argument="$*" sign="+" seconds expiry flags remaining expected_pid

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
  expected_pid="${session_pid}"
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

  launch timed "${expiry}" "${flags}" "" "${expected_pid}"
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

# Stops the active session and prints the result.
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
    elif [[ "${session_end_reason}" == expired && "${session_owns_assertion}" == true ]]; then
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
  launch timed $((now + seconds)) "-i" bedtime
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
