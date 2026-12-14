# shellcheck shell=bash
# Plain helper functions only: ShellSpec keywords cannot live in this file.
# Tests never start a real `caffeinate`: `caffeinate`, `ps` and `date` are fakes
# that are first in `${PATH}`, and `kill` is mocked per example with a shell
# function.

# Per-example setup: isolated state directory, fakes in `${PATH}`, safe
# `on_bedtime_start`.
setup_test_environment() {
  LUMOS_TEST_DIRECTORY="${SHELLSPEC_TMPBASE}/lumos_${SHELLSPEC_SPEC_NO}_${SHELLSPEC_EXAMPLE_NO}"
  mkdir -p "${LUMOS_TEST_DIRECTORY}"
  if [[ -z "${LUMOS_ORIGINAL_PATH:-}" ]]; then
    LUMOS_ORIGINAL_PATH="${PATH}"
  fi

  LUMOS_ORIGINAL_HOME="${HOME}"
  export HOME="${LUMOS_TEST_DIRECTORY}/home"
  export XDG_STATE_HOME="${LUMOS_TEST_DIRECTORY}/state"
  export TZ=UTC
  export LUMOS_FAKE_PID=""
  export LUMOS_FAKE_NOW=1791597600
  export LUMOS_CAFFEINATE_LOG="${LUMOS_TEST_DIRECTORY}/caffeinate.log"
  export LUMOS_KILL_LOG="${LUMOS_TEST_DIRECTORY}/kill.log"
  unset LUMOS_FAKE_COMMAND LUMOS_FAKE_NOW_FILE LUMOS_FAKE_PREVIOUS_PID
  umask 022

  # Fakes are written once per spec file (macOS scans fresh scripts on first
  # exec, which is slow). They only read exported `LUMOS_*` variables.
  LUMOS_FAKE_EXECUTABLES_DIRECTORY="${SHELLSPEC_TMPBASE}/lumos_bin_${SHELLSPEC_SPEC_NO}"
  if [[ ! -x "${LUMOS_FAKE_EXECUTABLES_DIRECTORY}/date" ]]; then
    write_fake_executables
  fi
  PATH="${LUMOS_FAKE_EXECUTABLES_DIRECTORY}:${LUMOS_ORIGINAL_PATH}"

  # Safety net: never dim the real display or keyboard from a spec.
  on_bedtime_start() { :; }
  start_session_end_worker() { :; }
}

# Writes the `caffeinate`, `ps` and `date` fakes into
# `${LUMOS_FAKE_EXECUTABLES_DIRECTORY}`.
write_fake_executables() {
  mkdir -p "${LUMOS_FAKE_EXECUTABLES_DIRECTORY}"
  # Logs its arguments and exits.
  cat > "${LUMOS_FAKE_EXECUTABLES_DIRECTORY}/caffeinate" << 'FAKE'
#!/bin/sh
echo "$*" >> "${LUMOS_CAFFEINATE_LOG}"
exit 0
FAKE
  # Reports the fake assertions that can overlap during replacement.
  cat > "${LUMOS_FAKE_EXECUTABLES_DIRECTORY}/ps" << 'FAKE'
#!/bin/sh
if [ "$1" = "-p" ]; then
  if [ -n "$2" ] && { [ "$2" = "${LUMOS_FAKE_PID}" ] || [ "$2" = "${LUMOS_FAKE_PREVIOUS_PID:-}" ]; }; then
    if [ "$3" = "-o" ]; then echo "${LUMOS_FAKE_COMMAND:-lumos-caffeinate -i -t 60}"; fi
    exit 0
  fi
  exit 1
fi
exec /bin/ps "$@"
FAKE
  cat > "${LUMOS_FAKE_EXECUTABLES_DIRECTORY}/date" << 'FAKE'
#!/bin/sh
if [ "$1" = "+%s" ]; then
  if [ -n "${LUMOS_FAKE_NOW_FILE:-}" ] && [ -f "${LUMOS_FAKE_NOW_FILE}" ]; then
    cat "${LUMOS_FAKE_NOW_FILE}"
  else
    echo "${LUMOS_FAKE_NOW}"
  fi
  exit 0
fi
exec /bin/date "$@"
FAKE
  chmod +x "${LUMOS_FAKE_EXECUTABLES_DIRECTORY}/caffeinate" "${LUMOS_FAKE_EXECUTABLES_DIRECTORY}/ps" \
    "${LUMOS_FAKE_EXECUTABLES_DIRECTORY}/date"
}

# Per-example teardown: stops the fake process, drops mocks, restores `${PATH}`.
teardown_test_environment() {
  if [[ -n "${LUMOS_FAKE_PID:-}" ]]; then
    # `command` bypasses the `kill` function mock.
    command kill "${LUMOS_FAKE_PID}" 2> /dev/null || true
    wait "${LUMOS_FAKE_PID}" 2> /dev/null || true
  fi
  unset -f kill
  PATH="${LUMOS_ORIGINAL_PATH}"
  export HOME="${LUMOS_ORIGINAL_HOME}"
  rm -rf "${LUMOS_TEST_DIRECTORY}"
}

# Spawns a real harmless `sleep` that the fake `ps` reports as `caffeinate`.
spawn_fake_process() {
  sleep 300 > /dev/null 2>&1 < /dev/null &
  LUMOS_FAKE_PID=$!
  export LUMOS_FAKE_PID
}

# Uses a short-lived real process so an unmocked end worker sees a live PID.
use_live_caffeinate() {
  start_caffeinate() {
    local ready="${LUMOS_TEST_DIRECTORY}/caffeinate-ready"
    (
      exec 200>&-
      trap 'exit 0' TERM
      touch "${ready}"
      for _ in {1..100}; do sleep 0.1; done
    ) < /dev/null > /dev/null 2>&1 &
    LUMOS_FAKE_PREVIOUS_PID="${LUMOS_FAKE_PID}"
    LUMOS_FAKE_PID=$!
    export LUMOS_FAKE_PREVIOUS_PID
    export LUMOS_FAKE_PID
    while [[ ! -e "${ready}" ]]; do sleep 0.01; done
  }
}

# Advances the fake clock past a short session and waits for its end worker.
expire_short_session() {
  local worker_pid=$!
  echo $((LUMOS_FAKE_NOW + 2)) > "${LUMOS_FAKE_NOW_FILE}"
  wait "${worker_pid}"
  wait "${LUMOS_FAKE_PID}" 2> /dev/null || true
}

# Writes current session state. Multiline input is preserved for malformed
# record tests; a valid single-line header gets its command from `${2}` or kind.
write_session_state() {
  local content="${1}" command="${2:-}"
  mkdir -p "${XDG_STATE_HOME}/lumos"
  if [[ "${content}" != *$'\n'* ]]; then
    local pid kind value flags extra
    read -r pid kind value flags extra <<< "${content}"
    if [[ "${pid}" =~ ^[1-9][0-9]*$ && "${value}" =~ ^[1-9][0-9]*$ \
      && "${flags}" == -i && (-z "${extra}" || "${extra}" == -d) ]]; then
      case "${kind}" in
        timed) command="${command:-start}" ;;
        watch | run) command="${command:-${kind}}" ;;
      esac
      if [[ -n "${command}" ]]; then content+=$'\n'"${command}"; fi
    fi
  fi
  printf '%s\n' "${content}" > "${XDG_STATE_HOME}/lumos/session"
}

# Holds the lock, and after 0.3 seconds writes a session state for the fake
# process and releases the lock, like a parallel `launch` finishing.
hold_lock_then_write_session() {
  local ready="${LUMOS_TEST_DIRECTORY}/lock-ready"
  mkdir -p "${XDG_STATE_HOME}/lumos"
  (
    acquire_lock
    touch "${ready}"
    sleep 0.3
    printf '%s\n%s\n' "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i" start \
      > "${XDG_STATE_HOME}/lumos/session"
    release_lock
  ) > /dev/null 2>&1 &
  while [[ ! -e "${ready}" ]]; do sleep 0.01; done
}

# Prints `lock=present|absent` for the lock directory.
report_lock() {
  if (
    exec 200>&-
    /usr/bin/perl -e \
      'open(my $lock, ">>", $ARGV[0]) or exit 1; exit(flock($lock, 6) ? 0 : 1)' \
      "$(state_file).flock"
  ); then
    echo "lock=absent"
  else
    echo "lock=present"
  fi
}

# Replaces `on_bedtime_start` with a logger that records whether the session
# state already existed, so a call and its order are observable.
log_bedtime_start() {
  on_bedtime_start() {
    local order="before launch"
    if [[ -e "${XDG_STATE_HOME}/lumos/session" ]]; then
      order="after launch"
    fi
    echo "on_bedtime_start called ${order}" >> "${LUMOS_TEST_DIRECTORY}/bedtime.log"
  }
}

# Replaces `kill` with a logger: `<arguments> state=<PID in state file>`.
mock_kill() {
  kill() {
    local state_pid=""
    if [[ -f "${XDG_STATE_HOME}/lumos/session" ]]; then
      read -r state_pid _ < "${XDG_STATE_HOME}/lumos/session" || true
    fi
    echo "$* state=${state_pid}" >> "${LUMOS_KILL_LOG}"
  }
}

# Prints the `caffeinate` log once it has `${1:-1}` lines (max 50 x 0.05s).
caffeinate_log() {
  local want="${1:-1}" tries=0
  touch "${LUMOS_CAFFEINATE_LOG}"
  while ((tries < 50)) && (($(wc -l < "${LUMOS_CAFFEINATE_LOG}") < want)); do
    sleep 0.05
    tries=$((tries + 1))
  done
  cat "${LUMOS_CAFFEINATE_LOG}" 2> /dev/null || true
}

# Prints the kill log (nothing if `kill` was never called).
kill_log() {
  cat "${LUMOS_KILL_LOG}" 2> /dev/null || true
}

# Prints `state=present|absent` and `kills=<count>`.
report_state_and_kills() {
  if [[ -e "${XDG_STATE_HOME}/lumos/session" ]]; then
    echo "state=present"
  else
    echo "state=absent"
  fi
  echo "kills=$(kill_log | wc -l | tr -d ' ')"
}

# Writes a stale/malformed state for the case named `${1}`.
write_stale_state() {
  local future=$((LUMOS_FAKE_NOW + 3600))
  case "${1}" in
    dead) write_session_state "999999 timed ${future} -i" ;;
    other)
      spawn_fake_process
      export LUMOS_FAKE_COMMAND="nvim caffeinate.md"
      write_session_state "${LUMOS_FAKE_PID} timed ${future} -i"
      ;;
    foreign)
      spawn_fake_process
      export LUMOS_FAKE_COMMAND="caffeinate -i -t 60"
      write_session_state "${LUMOS_FAKE_PID} timed ${future} -i"
      ;;
    garbage) write_session_state "garbage" ;;
    badvalue) write_session_state "12 timed abc -i" ;;
    badkind) write_session_state "12 other 5 -i" ;;
    badflags) write_session_state "12 timed 5 -x" ;;
    leadzero)
      spawn_fake_process
      write_session_state "${LUMOS_FAKE_PID} timed 08 -i"
      ;;
    empty)
      mkdir -p "${XDG_STATE_HOME}/lumos"
      : > "${XDG_STATE_HOME}/lumos/session"
      ;;
  esac
}

# Runs `"$@"` in a subshell with real strict mode. `errexit` is ignored under
# `When call` (even in a subshell), so tests of "does not abort" must use
# `When run strict <function>`.
strict() {
  (
    set -euo pipefail
    "$@"
  )
}
