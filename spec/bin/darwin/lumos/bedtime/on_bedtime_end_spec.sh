# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/bedtime/spec_helper.sh"

Describe 'on_bedtime_end'
  BeforeEach 'setup_bedtime_start_test'
  AfterEach 'teardown_bedtime_start_test'
  It 'restores both levels and automatic brightness when replacing bedtime'
    use_live_caffeinate
    start_session_end_worker() { :; }
    replace_bedtime_with_start() {
      command_bedtime 1h > /dev/null
      command_start 2h
      tail -n 1 "$(state_file)"
    }

    When call replace_bedtime_with_start

    The status should be success
    The line 1 of output should eq 'Lumos started: 2h (-i)'
    The line 2 of output should eq start
    The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq '0.6250'
    The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq '0.3750'
    The contents of file "${BEDTIME_AUTO_STATE}" should eq enabled
    The path "$(bedtime_snapshot_file)" should not be exist
  End

  It 'keeps one retry job across repeated failed stops'
    write_bedtime_snapshot 123 456 enabled - - - -
    echo disabled > "${BEDTIME_AUTO_STATE}"
    export BEDTIME_FAIL_AUTO_ENABLE_FILE="${LUMOS_TEST_DIRECTORY}/reject-auto-enable"
    touch "${BEDTIME_FAIL_AUTO_ENABLE_FILE}"
    sleep() {
      echo retry >> "${LUMOS_TEST_DIRECTORY}/retries"
      while [[ -f "${BEDTIME_FAIL_AUTO_ENABLE_FILE}" ]]; do /bin/sleep 0.02; done
    }
    stop_and_wait_for_restore() {
      command_stop
      command_stop
      command_stop
      rm -f "${BEDTIME_FAIL_AUTO_ENABLE_FILE}"
      wait
      cat "${LUMOS_TEST_DIRECTORY}/retries"
      cat "${BEDTIME_AUTO_STATE}"
    }

    When call stop_and_wait_for_restore

    The status should be success
    The stderr should include 'Could not re-enable automatic brightness'
    The line 1 of output should eq 'Lumos inactive'
    The line 2 of output should eq 'Lumos inactive'
    The line 3 of output should eq 'Lumos inactive'
    The line 4 of output should eq 'retry'
    The line 5 of output should eq 'enabled'
    The lines of output should eq 5
    The path "$(bedtime_snapshot_file)" should not be exist
  End

  It 'can replace a killed retry worker while its external sleeper is still running'
    write_bedtime_snapshot 123 456 enabled - - - -
    echo disabled > "${BEDTIME_AUTO_STATE}"
    export BEDTIME_FAIL_AUTO_ENABLE_FILE="${LUMOS_TEST_DIRECTORY}/reject-auto-enable"
    touch "${BEDTIME_FAIL_AUTO_ENABLE_FILE}"
    sleep() {
      /bin/sh -c '
        touch "$1"
        while [ -f "$2" ]; do /bin/sleep 0.02; done
      ' sh "${LUMOS_TEST_DIRECTORY}/retry-sleeping" "${BEDTIME_FAIL_AUTO_ENABLE_FILE}"
    }
    replace_retry_and_report() {
      local old_worker new_worker
      command_stop > /dev/null
      old_worker=$!
      for _ in {1..100}; do
        [[ ! -e "${LUMOS_TEST_DIRECTORY}/retry-sleeping" ]] || break
        /bin/sleep 0.02
      done
      if [[ ! -e "${LUMOS_TEST_DIRECTORY}/retry-sleeping" ]]; then
        rm -f "${BEDTIME_FAIL_AUTO_ENABLE_FILE}"
        wait "${old_worker}"
        return 1
      fi
      {
        command kill -KILL "${old_worker}"
        wait "${old_worker}" || true
      } 2> /dev/null
      command_stop > /dev/null
      new_worker=$!
      rm -f "${BEDTIME_FAIL_AUTO_ENABLE_FILE}"
      wait "${new_worker}" 2> /dev/null || true
      [[ "${old_worker}" != "${new_worker}" ]] && echo 'retry rescheduled'
      cat "${BEDTIME_AUTO_STATE}"
    }

    When call replace_retry_and_report

    The status should be success
    The stderr should include 'Could not re-enable automatic brightness'
    The line 1 of output should eq 'retry rescheduled'
    The line 2 of output should eq 'enabled'
    The path "$(bedtime_snapshot_file)" should not be exist
  End

  It 'leaves a superseding owner untouched when an old worker retries'
    write_bedtime_snapshot 456 789 enabled - - - -
    echo disabled > "${BEDTIME_AUTO_STATE}"

    When call on_bedtime_end expired 123 456

    The status should be success
    The path "${BEDTIME_LIGHT_LOG}" should not be exist
    The contents of file "$(bedtime_snapshot_file)" should eq '456 789 enabled - - - -'
    The contents of file "${BEDTIME_AUTO_STATE}" should eq disabled
  End

End
