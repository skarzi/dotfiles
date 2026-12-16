# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"

Describe 'command_stop'
  BeforeEach 'setup_test_environment'
  AfterEach 'teardown_test_environment'

  It 'reports inactive without a session and kills nothing'
    mock_kill
    stop_without_session_and_report_kills() {
      command_stop
      report_state_and_kills
    }

    When call stop_without_session_and_report_kills

    The line 1 of output should eq 'Lumos inactive'
    The line 3 of output should eq 'kills=0'
  End

  stop_and_report_kill_and_state() {
    command_stop
    kill_log
    report_state_and_kills
  }

  It 'kills only the stored PID and clears the state'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i"
    mock_kill

    When call stop_and_report_kill_and_state

    The line 1 of output should eq 'Lumos stopped'
    The line 2 of output should eq "-TERM ${LUMOS_FAKE_PID} state=${LUMOS_FAKE_PID}"
    The line 3 of output should eq 'state=absent'
    The line 4 of output should eq 'kills=1'
  End

  It 'ignores a failing kill'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i"
    kill() { return 1; }
    stop_with_failing_kill_and_report_state() {
      command_stop
      report_state_and_kills
    }

    When run strict stop_with_failing_kill_and_report_state

    The status should be success
    The line 1 of output should eq 'Lumos stopped'
    The line 2 of output should eq 'state=absent'
  End

  It 'removes the lock afterwards'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i"
    mock_kill
    stop_and_report_lock() {
      command_stop
      report_lock
    }

    When call stop_and_report_lock

    The line 1 of output should eq 'Lumos stopped'
    The line 2 of output should eq 'lock=absent'
  End

  It 'waits for a held lock and reads the session inside it'
    spawn_fake_process
    mock_kill
    hold_lock_then_write_session
    stop_after_wait_and_show_kill_log() {
      command_stop
      kill_log
      report_lock
    }

    When call stop_after_wait_and_show_kill_log

    The line 1 of output should eq 'Lumos stopped'
    The line 2 of output should match pattern "-TERM ${LUMOS_FAKE_PID} state=*"
    The line 3 of output should eq 'lock=absent'
  End

  It 'does not create the state directory when there is none'
    stop_and_report_state_directory() {
      command_stop
      if [[ -e "${XDG_STATE_HOME}/lumos" ]]; then
        echo "directory=present"
      else
        echo "directory=absent"
      fi
    }

    When call stop_and_report_state_directory

    The status should be success
    The line 1 of output should eq 'Lumos inactive'
    The line 2 of output should eq 'directory=absent'
  End

  It 'leaves a session symlink and its target intact'
    spawn_fake_process
    mock_kill
    target="${LUMOS_TEST_DIRECTORY}/other-record"
    initial_record="${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i"$'\n'start
    printf '%s\n' "${initial_record}" > "${target}"
    mkdir -p "${XDG_STATE_HOME}/lumos"
    ln -s "${target}" "$(state_file)"

    When call command_stop

    The status should be success
    The output should eq 'Lumos inactive'
    The contents of file "${target}" should eq "${initial_record}"
    The path "$(state_file)" should be exist
    The path "${LUMOS_KILL_LOG}" should not be exist
  End

  It 'does not signal the shell invoking stop'
    stop_with_self_pid() {
      local LUMOS_FAKE_PID="$$" LUMOS_FAKE_COMMAND="/bin/bash /tmp/lumos.sh stop"
      export LUMOS_FAKE_PID LUMOS_FAKE_COMMAND
      write_session_state "$$ timed $((LUMOS_FAKE_NOW + 300)) -i"$'\n'start
      mock_kill
      command_stop
    }

    When call stop_with_self_pid

    The status should be success
    The output should eq 'Lumos inactive'
    The path "${LUMOS_KILL_LOG}" should not be exist
    The path "$(state_file)" should be file
  End

  It 'restores an automatic-brightness override owned by the stopped session'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i" bedtime
    write_bedtime_snapshot "${LUMOS_FAKE_PID}" $((LUMOS_FAKE_NOW + 3600)) enabled - - - -
    mock_kill
    on_bedtime_end() {
      echo "restore:$*" > "${LUMOS_TEST_DIRECTORY}/restore.log"
    }
    stop_and_report_restore() {
      command_stop
      cat "${LUMOS_TEST_DIRECTORY}/restore.log"
    }

    When call stop_and_report_restore

    The status should be success
    The line 1 of output should eq 'Lumos stopped'
    The line 2 of output should eq "restore:stopped ${LUMOS_FAKE_PID} $((LUMOS_FAKE_NOW + 3600))"
  End

  It 'ends an expired session through its recorded command'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed ${LUMOS_FAKE_NOW} -i"$'\n'start
    mock_kill
    on_start_end() { echo "end:$*"; }

    When call command_stop

    The status should be success
    The line 1 of output should eq "end:expired ${LUMOS_FAKE_PID} ${LUMOS_FAKE_NOW}"
    The line 2 of output should eq 'Lumos inactive'
  End

  It 'retries restoring an orphaned bedtime override with no session'
    mkdir -p "${XDG_STATE_HOME}/lumos"
    write_bedtime_snapshot 123 456 enabled - - - -
    on_bedtime_end() { echo "restore:$2"; }

    When call command_stop

    The status should be success
    The line 1 of output should eq 'restore:123'
    The line 2 of output should eq 'Lumos inactive'
  End
End
