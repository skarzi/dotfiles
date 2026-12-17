# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"

Describe 'command_start'
  BeforeEach 'setup_test_environment'
  AfterEach 'teardown_test_environment'

  It 'starts caffeinate with -i and records the state'
    start_and_show_launch() {
      command_start 1h
      caffeinate_log
      head -n 1 "$(state_file)"
    }

    When call start_and_show_launch

    The status should be success
    The line 1 of output should eq 'Lumos started: 1h (-i)'
    The line 2 of output should eq '-i -t 3600'
    The line 3 of output should match pattern "[0-9]* timed 1791601200 -i"
  End

  It 'starts caffeinate for a compound duration with the display flag'
    start_and_show_launch() {
      command_start 2d --display 3h 45m
      caffeinate_log
      head -n 1 "$(state_file)"
    }

    When call start_and_show_launch

    The status should be success
    The line 1 of output should eq 'Lumos started: 2d 3h 45m (-i -d)'
    The line 2 of output should eq '-i -d -t 186300'
    The line 3 of output should match pattern "[0-9]* timed 1791783900 -i -d"
  End

  Describe 'when idle is required'
    guarded_start_and_report() {
      trap 'cat "$(state_file)"; report_state_and_kills; report_lock' EXIT
      command_start --if-idle -d 1h
    }

    It 'starts a display-awake session when idle'
      start_and_show_launch() {
        command_start -d '1h 30m' --if-idle
        caffeinate_log
      }

      When call start_and_show_launch

      The status should be success
      The line 1 of output should eq 'Lumos started: 1h 30m (-i -d)'
      The line 2 of output should eq '-i -d -t 5400'
    End

    It 'leaves a session published while waiting for the lock untouched'
      spawn_fake_process
      hold_lock_then_write_session
      mock_kill
      start_session_assertion() { printf 'unexpected assertion launch\n'; }

      When run strict guarded_start_and_report

      The status should be failure
      The stderr should eq 'lumos: Stop the current Lumos session before starting a new one.'
      The lines of output should eq 5
      The line 1 of output should eq "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i"
      The line 2 of output should eq 'start'
      The line 4 of output should eq 'kills=0'
      The line 5 of output should eq 'lock=absent'
    End

    It 'leaves an expired session whose assertion is still owned untouched'
      spawn_fake_process
      write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW - 1)) -i" bedtime
      mock_kill
      start_session_assertion() { printf 'unexpected assertion launch\n'; }
      on_bedtime_end() { printf 'unexpected end hook\n'; }
      recover_orphaned_bedtime() { printf 'unexpected recovery\n'; }

      When run strict guarded_start_and_report

      The status should be failure
      The stderr should eq 'lumos: Stop the current Lumos session before starting a new one.'
      The lines of output should eq 5
      The line 1 of output should eq "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW - 1)) -i"
      The line 2 of output should eq 'bedtime'
      The line 4 of output should eq 'kills=0'
      The line 5 of output should eq 'lock=absent'
    End
  End

  Describe 'with a display flag'
    Parameters
      "30m" "-d"
      "30m" "--display"
      "-d" "30m"
      "--display" "30m"
    End

    It "adds the display flag with $1 $2"
      start_with_flag_and_show_launch() {
        command_start "$1" "$2"
        caffeinate_log
        head -n 1 "$(state_file)"
      }

      When call start_with_flag_and_show_launch "$1" "$2"

      The line 1 of output should eq 'Lumos started: 30m (-i -d)'
      The line 2 of output should eq '-i -d -t 1800'
      The line 3 of output should match pattern "[0-9]* timed 1791599400 -i -d"
    End
  End

  It 'rejects a bad duration'
    When call command_start 1h garbage

    The status should be failure
    The stderr should include "lumos: Duration must look like 30s, 1h30m or '2d 3h 45m'."
    The stderr should include 'Usage:'
  End

  It 'rejects a missing duration'
    When call command_start

    The status should be failure
    The stderr should include 'lumos: Duration must look like'
  End

  It 'rejects an unknown flag and starts nothing'
    start_with_unknown_flag_and_report_state() {
      local status=0
      command_start 1h --dispaly || status=$?
      report_state_and_kills
      return "${status}"
    }

    When call start_with_unknown_flag_and_report_state

    The status should be failure
    The stderr should include 'lumos: Unknown option: --dispaly.'
    The stderr should include 'Usage:'
    The output should include 'state=absent'
  End

  It 'drops the flags of the replaced session'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i -d"
    mock_kill

    When call command_start 1h

    The output should eq 'Lumos started: 1h (-i)'
  End

  It 'kills the replaced session only after recording the new one'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i"
    mock_kill
    replace_session_and_show_kill_log() {
      command_start 1h > /dev/null
      kill_log
    }

    When call replace_session_and_show_kill_log

    The output should match pattern "-TERM ${LUMOS_FAKE_PID} state=[0-9]*"
    The output should not end with "state=${LUMOS_FAKE_PID}"
  End

  It 'ignores a failing kill of the old PID'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i"
    kill() { return 1; }

    When run strict command_start 1h

    The status should be success
    The output should eq 'Lumos started: 1h (-i)'
  End
End
