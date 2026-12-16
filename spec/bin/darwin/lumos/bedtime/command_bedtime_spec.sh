# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"

Describe 'command_bedtime'
  BeforeEach 'setup_test_environment'
  AfterEach 'teardown_test_environment'

  # Runs `command_bedtime "$@"`, then shows the `caffeinate` log, the bedtime
  # log and the state file.
  bedtime_and_show_launch() {
    command_bedtime "$@"
    caffeinate_log
    cat "${LUMOS_TEST_DIRECTORY}/bedtime.log"
    cat "$(state_file)"
  }

  # Runs `command_bedtime "$@"`, then shows the bedtime log and the state
  # report.
  bedtime_and_report_state() {
    local status=0
    command_bedtime "$@" || status=$?
    cat "${LUMOS_TEST_DIRECTORY}/bedtime.log" 2> /dev/null || true
    report_state_and_kills
    return "${status}"
  }

  It 'keeps awake for 12h without the display flag, then calls on_bedtime_start'
    log_bedtime_start

    When call bedtime_and_show_launch

    The status should be success
    The line 1 of output should eq 'Bedtime mode on: awake 12h (-i)'
    The line 2 of output should eq '-i -t 43200'
    The line 3 of output should eq 'on_bedtime_start called after launch'
    The line 4 of output should match pattern '[0-9]* timed 1791640800 -i'
    The line 5 of output should eq 'bedtime'
  End

  It 'prepares bedtime while the launch lock is held'
    on_bedtime_start() {
      report_lock
    }

    When call command_bedtime 1h

    The status should be success
    The line 1 of output should eq 'lock=present'
    The line 2 of output should eq 'Bedtime mode on: awake 1h (-i)'
  End

  Describe 'with a duration'
    Parameters
      1d 86400
      8h 28800
      90m 5400
      30s 30
      "1h 30m" 5400
    End

    It "keeps awake for the given $1"
      log_bedtime_start

      When call bedtime_and_show_launch "$1"

      The status should be success
      The line 1 of output should eq "Bedtime mode on: awake $1 (-i)"
      The line 2 of output should eq "-i -t $2"
      The line 3 of output should eq 'on_bedtime_start called after launch'
    End
  End

  It 'joins separate duration arguments'
    log_bedtime_start

    When call bedtime_and_show_launch 1h 30m

    The status should be success
    The line 1 of output should eq 'Bedtime mode on: awake 1h 30m (-i)'
    The line 2 of output should eq '-i -t 5400'
  End

  Describe 'with a bad duration'
    Parameters
      "0m"
      "0d"
      "5w"
      "abc"
      "-5m"
      "30m1h"
      ""
    End

    It "rejects '$1' before dimming"
      log_bedtime_start

      When call bedtime_and_report_state "$1"

      The status should be failure
      The stderr should include "lumos: Duration must look like 30s, 1h30m or '2d 3h 45m'."
      The stderr should include 'Usage:'
      The output should not include 'on_bedtime_start called'
      The output should include 'state=absent'
    End
  End

  It 'rejects a repeated unit across arguments before dimming'
    log_bedtime_start

    When call bedtime_and_report_state 8h 9h

    The status should be failure
    The stderr should include 'lumos: Duration must look like'
    The stderr should include 'Usage:'
    The output should not include 'on_bedtime_start called'
    The output should include 'state=absent'
  End

  It 'does not dim when launch fails'
    log_bedtime_start
    mkdir -p "${XDG_STATE_HOME}"
    : > "${XDG_STATE_HOME}/lumos"

    When run strict command_bedtime

    The status should be failure
    The stderr should include 'lumos: Cannot create the state directory.'
    The path "${LUMOS_TEST_DIRECTORY}/bedtime.log" should not be exist
  End

  It 'keeps going when the dimming scripts fail, after the session started'
    export LUMOS_TEST_DIRECTORY
    mkdir -p "${LUMOS_TEST_DIRECTORY}/home/dotfiles/bin/darwin"
    for dimmer in display_light.sh keyboard_light.sh; do
      cat > "${LUMOS_TEST_DIRECTORY}/home/dotfiles/bin/darwin/${dimmer}" << 'FAKE'
#!/bin/sh
state=absent
if [ -e "${XDG_STATE_HOME}/lumos/session" ]; then state=present; fi
case "$*" in
  'auto get' | get | 'bedtime get')
    echo "$(basename "$0") $* state=${state}" >> "${LUMOS_TEST_DIRECTORY}/dimming.log"
    case "$1" in
      auto) echo disabled ;;
      get) echo 0.5000 ;;
      bedtime) echo '0.5000 enabled 42' ;;
    esac
    ;;
  'set 0' | 'bedtime set 42 0')
    snapshot=absent
    if [ -f "${XDG_STATE_HOME}/lumos/session.bedtime" ]; then snapshot=present; fi
    echo "$(basename "$0") $* state=${state} snapshot=${snapshot}" >> "${LUMOS_TEST_DIRECTORY}/dimming.log"
    exit 7
    ;;
esac
FAKE
      chmod +x "${LUMOS_TEST_DIRECTORY}/home/dotfiles/bin/darwin/${dimmer}"
    done
    run_lumos_script_bedtime_with_failing_dimmers() {
      HOME="${LUMOS_TEST_DIRECTORY}/home" "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh" bedtime 1h
    }

    When run run_lumos_script_bedtime_with_failing_dimmers

    The status should be success
    The output should include 'Bedtime mode on: awake 1h (-i)'
    The stderr should include 'lumos: Could not dim the display.'
    The stderr should include 'lumos: Could not dim the keyboard.'
    The contents of file "${LUMOS_TEST_DIRECTORY}/dimming.log" should include "display_light.sh auto get state=present
display_light.sh get state=present
keyboard_light.sh bedtime get state=present
display_light.sh set 0 state=present snapshot=present
keyboard_light.sh bedtime set 42 0 state=present snapshot=present"
  End
End
