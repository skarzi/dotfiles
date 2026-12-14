# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"

Describe 'start_session_end_worker'
  BeforeEach 'setup_test_environment'
  AfterEach 'teardown_test_environment'

  It 'delivers natural expiry once to a non-bedtime command'
    source "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
    export LUMOS_FAKE_NOW_FILE="${LUMOS_TEST_DIRECTORY}/now"
    use_live_caffeinate
    on_start_end() { echo "$1" >> "${LUMOS_TEST_DIRECTORY}/end.log"; }
    start_until_expiry() {
      command_start 1s
      expire_short_session
      command_stop
      cat "${LUMOS_TEST_DIRECTORY}/end.log"
    }

    When call start_until_expiry

    The status should be success
    The line 1 of output should eq 'Lumos started: 1s (-i)'
    The line 2 of output should eq 'Lumos inactive'
    The line 3 of output should eq 'expired'
    The lines of output should eq 3
  End

  It 'lets stop deliver the end hook once when a worker is watching'
    source "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
    use_live_caffeinate
    on_start_end() { echo "$1" >> "${LUMOS_TEST_DIRECTORY}/end.log"; }
    start_and_stop() {
      local worker_pid
      command_start 1h
      worker_pid=$!
      command_stop
      wait "${worker_pid}"
      cat "${LUMOS_TEST_DIRECTORY}/end.log"
    }

    When call start_and_stop

    The status should be success
    The line 1 of output should eq 'Lumos started: 1h (-i)'
    The line 2 of output should eq 'Lumos stopped'
    The line 3 of output should eq 'stopped'
    The lines of output should eq 3
  End

  It 'continues a replacement when hooks fail and writes only two lines'
    use_live_caffeinate
    on_watch_end() { echo "watch $1"; return 75; }
    on_start_start() { echo 'start hook'; return 1; }
    replace_despite_failed_hooks() {
      launch watch 4242 -i
      launch timed $((LUMOS_FAKE_NOW + 300)) -i
      cat "$(state_file)"
    }

    When call replace_despite_failed_hooks

    The status should be success
    The line 1 of output should eq 'watch replaced'
    The line 2 of output should eq 'start hook'
    The line 3 of output should match pattern "* timed $((LUMOS_FAKE_NOW + 300)) -i"
    The line 4 of output should eq 'start'
    The lines of output should eq 4
  End

  It 'leaves a malformed record intact without signaling its PID'
    source "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
    use_live_caffeinate
    mock_kill
    on_start_end() { echo 'end' >> "${LUMOS_TEST_DIRECTORY}/end.log"; }
    corrupt_while_watching() {
      local worker_pid
      launch timed $((LUMOS_FAKE_NOW + 300)) -i
      worker_pid=$!
      write_session_state "${LUMOS_FAKE_PID} timed bad -i"$'\n'start
      wait "${worker_pid}"
      cat "$(state_file)"
    }

    When call corrupt_while_watching

    The status should be success
    The line 1 of output should match pattern '* timed bad -i'
    The line 2 of output should eq 'start'
    The path "${LUMOS_KILL_LOG}" should not be exist
    The path "${LUMOS_TEST_DIRECTORY}/end.log" should not be exist
  End

  It 'keeps the predecessor identity when the successor hook queries status'
    source "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
    use_live_caffeinate
    on_start_end() { echo "$1 $2 $4" >> "${LUMOS_TEST_DIRECTORY}/end.log"; }
    on_watch_start() { command_status --short; }
    replace_and_query_status() {
      local old_worker
      command_start 1h > /dev/null
      old_worker=$!
      launch watch 4242 -i
      wait "${old_worker}"
      command_stop > /dev/null
      cat "${LUMOS_TEST_DIRECTORY}/end.log"
    }

    When call replace_and_query_status

    The status should be success
    The line 1 of output should eq 'w-4242'
    The line 2 of output should match pattern 'replaced [1-9]* watch'
    The lines of output should eq 2
  End

  Describe 'an assertion PID that now belongs to a foreign process'
    Parameters
      watch
      run
    End

    It 'ends promptly while the foreign process is still alive'
      source "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
      use_live_caffeinate
      start_caffeinate
      export LUMOS_FAKE_COMMAND="foreign worker"
      write_session_state "${LUMOS_FAKE_PID} $1 4242 -i"$'\n'"$1"
      on_watch_end() { echo "$1" > "${LUMOS_TEST_DIRECTORY}/end.log"; }
      on_run_end() { echo "$1" > "${LUMOS_TEST_DIRECTORY}/end.log"; }
      report_foreign_assertion() {
        start_session_end_worker "$1" "${LUMOS_FAKE_PID}" "$1" 4242
        wait "$!"
        command kill -0 "${LUMOS_FAKE_PID}" || return 1
        cat "${LUMOS_TEST_DIRECTORY}/end.log"
      }

      When call report_foreign_assertion "$1"

      The status should be success
      The output should eq 'exited'
      The path "$(state_file)" should be file
    End
  End

  Describe 'an expired record with a dead assertion'
    Parameters
      stop
      replacement
      worker
    End

    It 'reports expired without signaling a dead or foreign PID'
      write_session_state "999999 timed ${LUMOS_FAKE_NOW} -i"$'\n'start
      mock_kill
      on_start_end() { echo "$1 $2" >> "${LUMOS_TEST_DIRECTORY}/end.log"; }
      finish_expired_session() {
        case "$1" in
          stop) command_stop > /dev/null ;;
          replacement) command_start 1h > /dev/null ;;
          worker)
            source "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
            start_session_end_worker start 999999 timed "${LUMOS_FAKE_NOW}"
            wait "$!"
            ;;
        esac
        cat "${LUMOS_TEST_DIRECTORY}/end.log"
        kill_log
      }

      When call finish_expired_session "$1"

      The status should be success
      The output should eq 'expired 999999'
    End
  End
End
