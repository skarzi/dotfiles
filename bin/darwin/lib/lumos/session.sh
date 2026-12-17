# shellcheck shell=bash

# Manages Lumos state, assertion processes, locks, and session hooks.
# State stores `pid kind value flags` on the first line and the owner on the second.

# Prints the session state path to stdout using XDG_STATE_HOME or HOME.
state_file() {
  printf '%s\n' "${XDG_STATE_HOME:-${HOME}/.local/state}/lumos/session" || return 1
  return 0
}

# The name `caffeinate` runs under (`exec -a`), so only lumos sessions match.
CAFFEINATE_PROCESS_NAME="lumos-caffeinate"

# Checks whether PID `${1}` belongs to Lumos, including just before exec.
# Reads CAFFEINATE_PROCESS_NAME and returns 1 for an unrecognized PID.
is_lumos_assertion() {
  [[ "${1}" != "${$}" ]] || return 1
  case "$(ps -p "${1}" -o command= 2> /dev/null || true)" in
    "${CAFFEINATE_PROCESS_NAME}"\ * | *bash\ *lumos.sh*) return 0 ;;
  esac
  return 1
}

# Checks whether session kind `${1}` is timed and deadline `${2}` has passed
# as of epoch `${3}`. Returns 1 for every other session.
has_timed_session_expired() {
  [[ "${1}" == timed && "${2}" -le "${3}" ]] || return 1
  return 0
}

# Reads session fields, end reason and whether the assertion still belongs to
# Lumos. The caffeinate timer can outlive its wall-clock deadline.
# Globals:
#   session_pid, session_kind, session_value, session_flags, session_command,
#   session_generation, session_end_reason, is_session_assertion_owned and
#   session_now (set when available).
# Returns:
#   0 for an active session or 1 for a missing, invalid, or inactive session.
read_session() {
  local file stored_command number='[1-9][0-9]{0,11}'
  local -a record=()

  session_end_reason=exited is_session_assertion_owned=false session_command=""
  session_pid="" session_kind="" session_value="" session_flags="" session_generation=""
  file="$(state_file)"
  if [[ -L "${file}" || ! -f "${file}" ]]; then
    return 1
  fi

  mapfile -t record < "${file}" || return 1
  ((${#record[@]} == 2)) || return 1
  read -r session_pid session_kind session_value session_flags <<< "${record[0]}"
  stored_command="${record[1]}"
  if ! [[ "${session_pid}" =~ ^${number}$ && "${session_value}" =~ ^${number}$ && "${session_kind}" =~ ^(timed|watch|run)$ ]] \
    || ! [[ "${stored_command}" =~ ^[a-z][a-z0-9_]*$ ]] \
    || [[ "${stored_command}" == bedtime && "${session_kind}" != timed ]] \
    || [[ "${session_flags}" != "-i" && "${session_flags}" != "-i -d" ]]; then
    session_pid=""
    return 1
  fi
  session_command="${stored_command}"

  session_generation="${session_pid} ${session_kind} ${session_value} ${session_flags} ${session_command}"
  if is_lumos_assertion "${session_pid}"; then is_session_assertion_owned=true; fi

  session_now="$(date +%s)"
  if has_timed_session_expired "${session_kind}" "${session_value}" "${session_now}"; then
    session_end_reason=expired
    return 1
  fi
  [[ "${is_session_assertion_owned}" == true ]] || return 1
  session_end_reason=replaced
  return 0
}

# Invokes the optional hook for validated command `${1}` and event `${2}`.
# The remaining arguments are passed to the hook.
# Hooks run under lock and are best effort. A failure is not replayed.
# End hooks receive the reason, assertion PID, stored value and, for
# replacement, the successor command. Effects should be idempotent.
run_session_hook() {
  local hook="on_${1}_${2}"
  shift 2
  if declare -F "${hook}" > /dev/null; then
    "${hook}" "${@}"
    return "${?}"
  fi
  return 0
}

# Atomically publishes arguments `${2}` onward as lines in private file `${1}`.
# Returns 1 if the file or temporary path is unsafe or publication fails.
write_private_state() (
  local file="${1}"
  local temp="${file}.${$}"
  shift
  umask 077
  set -o noclobber
  [[ ! -L "${file}" && (! -e "${file}" || -f "${file}") && ! -L "${temp}" && ! -e "${temp}" ]] || return 1
  exec 3> "${temp}" || return 1
  if printf '%s\n' "${@}" >&3 && mv "${temp}" "${file}"; then return 0; fi
  rm -f "${temp}"
  return 1
)

# Signals PID `${1}` only if it is still our assertion and is neither this
# shell nor protected PID `${2}`.
# Returns 1 for a protected or unrecognized PID. Signaling is best effort.
terminate_assertion() {
  local pid="${1}"
  [[ -n "${pid}" && "${pid}" != "${BASHPID}" && "${pid}" != "${2}" ]] && is_lumos_assertion "${pid}" || return 1
  kill -TERM "${pid}" 2> /dev/null || true
  return 0
}

# Retires a validated session under lock for end reason `${1}`.
# Reads `session_command`, `session_pid` and `session_value` for the end hook.
# Returns 1 if the session record cannot be removed.
retire_session() {
  local reason="${1}" owner="${session_command}" pid="${session_pid}" value="${session_value}"
  if [[ -n "${pid}" ]]; then
    if { [[ "${reason}" != exited ]] && terminate_assertion "${pid}" ""; } || ! command kill -0 "${pid}" 2> /dev/null; then
      rm -f "$(state_file)" || return 1
    fi
    run_session_hook "${owner}" end "${reason}" "${pid}" "${value}" || true
  fi
  recover_orphaned_bedtime "${reason}" "${owner}" "${pid}" "${value}"
  return "${?}"
}

# Starts `caffeinate` with `${@}` as its arguments and CAFFEINATE_PROCESS_NAME
# as its process name. The worker ignores hangup. Its PID is available as `$!`.
start_caffeinate() {
  (
    trap '' HUP
    exec 200>&-
    exec -a "${CAFFEINATE_PROCESS_NAME}" caffeinate "${@}"
  ) > /dev/null 2>&1 &
  return 0
}

# Starts an assertion for kind `${1}` using deadline or watched PID `${2}`,
# flags `${3}`, and current epoch `${4}`. The new job PID is in `$!`.
start_session_assertion() {
  local kind="${1}" value="${2}" flags="${3}" now="${4}"
  if [[ "${kind}" == timed ]]; then
    # shellcheck disable=SC2086  # Flags are intentionally split.
    start_caffeinate ${flags} -t "$((value - now))"
  else
    # shellcheck disable=SC2086  # Flags are intentionally split.
    start_caffeinate ${flags} -w "${value}"
  fi
  return "${?}"
}

# Publishes the job with PID `${2}` in state file `${1}`. Arguments `${3}` and
# `${4}` are the remaining header fields and owning command. On write failure,
# terminates the job only if Bash still tracks it and returns 1.
publish_session_assertion() {
  local file="${1}" pid="${2}" job_label job_pid job=""
  while read -r job_label job_pid _; do
    if [[ "${job_pid}" == "${pid}" && "${job_label}" =~ ^\[([0-9]+)\] ]]; then
      job="%${BASH_REMATCH[1]}"
      break
    fi
  done <<< "$(jobs -l)"
  if write_private_state "${file}" "${pid} ${3}" "${4}"; then
    return 0
  fi
  if [[ -n "${job}" && "$(jobs -pr "${job}" 2> /dev/null)" == "${pid}" ]]; then
    kill -TERM "${job}" 2> /dev/null || true
  fi
  return 1
}

# Takes a Perl flock with mode `${2}` on descriptor `${1}`.
# Returns 1 if the descriptor cannot be opened or locked.
flock_descriptor() {
  /usr/bin/perl -e '
    open(my $lock, "<&=" . $ARGV[0]) or exit 1;
    exit(flock($lock, $ARGV[1]) ? 0 : 1);
  ' "${@}"
  return "${?}"
}

# Acquires the session lock on descriptor 200, or returns 1 on failure.
# Synchronous setters inherit the lock, so cleanup cannot overtake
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
  return "${?}"
}

# Watches the published generation until expiry, process exit or replacement.
# Arguments:
#   ${1}: Owning command.
#   ${2}: Assertion PID.
#   ${3}: Session kind.
#   ${4}: Deadline or watched PID.
#   ${5}: Caffeinate flags, defaulting to `-i`.
# The worker rechecks the session generation and end reason under the lock.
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
        exit "${?}"
      fi
      release_lock
    done
  ) < /dev/null > /dev/null 2>&1 &
  return 0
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
#   ${5}: Optional session fingerprint (`session_generation`) read by `adjust`.
#   ${6}: Whether to refuse if Lumos still owns a session assertion (`true`).
# Globals:
#   Reads the session fields, end reason and assertion ownership from `read_session`.
# Returns:
#   `1` if the state cannot be written (the new `caffeinate` is terminated), or
#   if the expected session changed or the command requires an idle session.
launch() {
  umask 077
  local new_kind="${1}" new_value="${2}" new_flags="${3}"
  local new_command="${4:-${new_kind/#timed/start}}"
  local expected_session_fingerprint="${5:-}" new_pid now file
  local is_idle_required="${6:-false}"
  [[ "${new_command}" != bedtime || "${new_kind}" == timed ]] || return 1
  now="$(date +%s)"
  file="$(state_file)"

  if has_timed_session_expired "${new_kind}" "${new_value}" "${now}"; then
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
  if has_timed_session_expired "${new_kind}" "${new_value}" "${now}"; then
    release_lock
    print_error "The session would end immediately."
    return 1
  fi
  read_session || true
  if [[ "${is_idle_required}" == true && "${is_session_assertion_owned}" == true ]]; then
    release_lock
    print_error 'Stop the current Lumos session before starting a new one.'
    return 1
  fi
  if [[ -n "${expected_session_fingerprint}" ]] \
    && [[ "${session_end_reason}" != replaced
      || "${session_generation}" != "${expected_session_fingerprint}" ]]; then
    release_lock
    print_error "The session changed. Retry the command."
    return 1
  fi
  if [[ -f "${file}" && ! -L "${file}" && -z "${session_pid}" ]]; then
    recover_orphaned_bedtime expired "" "" "" "${now}"
    release_lock
    print_error "Cannot write the session state."
    return 1
  fi
  if [[ "${new_kind}" == run && "${session_end_reason}" == replaced ]]; then
    release_lock
    print_error "A session is already active. Run \`lumos stop\` first."
    return 1
  fi
  # Hooks can load the successor and overwrite the shared session fields.
  local old_command="${session_command}" old_pid="${session_pid}"
  local old_value="${session_value}" old_reason="${session_end_reason}"
  if [[ -n "${expected_session_fingerprint}" ]]; then new_command="${old_command}"; fi

  start_session_assertion "${new_kind}" "${new_value}" "${new_flags}" "${now}"
  new_pid="${!}"
  if ! publish_session_assertion "${file}" "${new_pid}" "${new_kind} ${new_value} ${new_flags}" "${new_command}"; then
    release_lock
    print_error "Cannot write the session state."
    return 1
  fi
  start_session_end_worker "${new_command}" "${new_pid}" "${new_kind}" "${new_value}" "${new_flags}" || true
  if [[ "${old_reason}" != exited ]]; then terminate_assertion "${old_pid}" "${new_pid}" || true; fi
  if [[ -n "${expected_session_fingerprint}" ]]; then
    run_session_hook "${new_command}" transfer "${new_pid}" "${new_value}" "${old_pid}" "${old_value}" || true
  else
    if [[ -n "${old_pid}" ]]; then
      run_session_hook "${old_command}" end "${old_reason}" "${old_pid}" "${old_value}" "${new_command}" || true
    fi
    run_session_hook "${new_command}" start "${new_pid}" "${new_value}" || true
  fi
  recover_orphaned_bedtime "${old_reason}" "${old_command}" "${old_pid}" "${old_value}"
  release_lock
  return "${?}"
}
