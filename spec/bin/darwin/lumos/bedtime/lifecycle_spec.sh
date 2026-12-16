# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/bedtime/spec_helper.sh"

Describe 'bedtime lifecycle'
  BeforeEach 'setup_bedtime_start_test'
  AfterEach 'teardown_bedtime_start_test'
  It 'restores the owned generation at expiry in a detached process'
    use_live_caffeinate
    start_caffeinate
    write_session_state "${LUMOS_FAKE_PID} timed ${LUMOS_FAKE_NOW} -i"$'\n'bedtime
    write_bedtime_snapshot "${LUMOS_FAKE_PID}" "${LUMOS_FAKE_NOW}" enabled - - - -
    echo disabled > "${BEDTIME_AUTO_STATE}"
    wait_for_detached_restore() {
      local attempt=0
      start_session_end_worker bedtime "${LUMOS_FAKE_PID}" timed "${LUMOS_FAKE_NOW}"
      while [[ "$(cat "${BEDTIME_AUTO_STATE}")" != enabled
        || -e "$(bedtime_snapshot_file)" ]] \
        && ((attempt < 50)); do
        sleep 0.05
        attempt=$((attempt + 1))
      done
      cat "${BEDTIME_AUTO_STATE}"
      if [[ -e "$(bedtime_snapshot_file)" ]]; then
        echo 'owner=present'
      else
        echo 'owner=absent'
      fi
    }

    When call wait_for_detached_restore

    The status should be success
    The line 1 of output should eq 'enabled'
    The line 2 of output should eq 'owner=absent'
  End

  It 'ends at its deadline with originally disabled automatic brightness'
    echo disabled > "${BEDTIME_AUTO_STATE}"
    echo disabled > "${BEDTIME_KEYBOARD_AUTO}"
    export LUMOS_FAKE_NOW_FILE="${LUMOS_TEST_DIRECTORY}/now"
    use_live_caffeinate
    bedtime_until_expiry() {
      command_bedtime 1s
      expire_short_session
      cat "${BEDTIME_LIGHT_LOG}"
    }

    When call bedtime_until_expiry

    The status should be success
    The output should include 'display:set 0'
    The output should include 'display:set 0.6250'
    The output should include 'keyboard:bedtime set 42 0.3750'
    The output should include 'keyboard:bedtime auto 42 disabled'
    The output should not include 'display:auto enable'
    The contents of file "${BEDTIME_AUTO_STATE}" should eq disabled
    The contents of file "${BEDTIME_KEYBOARD_AUTO}" should eq disabled
    The path "$(state_file)" should not be exist
    The path "$(bedtime_snapshot_file)" should not be exist
  End

  Describe 'when replacement finds a damaged session record'
    Parameters
      expired cleared enabled 1
      due cleared enabled 1
      failed retained disabled 1
      future retained disabled 0
    End

    It 'recovers only an override with a known elapsed deadline'
      damaged_record='222 timed damaged -i'$'\n'bedtime
      marker="222 $((LUMOS_FAKE_NOW - 1))"
      case "$1" in
        due) marker="222 ${LUMOS_FAKE_NOW}" ;;
        future) marker="222 $((LUMOS_FAKE_NOW + 300))" ;;
        failed) export BEDTIME_FAIL_AUTO_ENABLE=true ;;
      esac
      write_session_state "${damaged_record}"
      read -r marker_pid marker_deadline <<< "${marker}"
      write_bedtime_snapshot "${marker_pid}" "${marker_deadline}" enabled - - - -
      echo disabled > "${BEDTIME_AUTO_STATE}"
      sleep() {
        if [[ "$1" == 30 ]]; then
          touch "${LUMOS_TEST_DIRECTORY}/retry-scheduled"
          return 1
        fi
        /bin/sleep "$@"
      }
      replace_damaged_record() {
        local status=0
        launch timed $((LUMOS_FAKE_NOW + 60)) -i || status=$?
        if [[ "$1" == failed ]]; then
          wait "$!" || return 2
          [[ -f "${LUMOS_TEST_DIRECTORY}/retry-scheduled" ]] || return 2
        fi
        if [[ -f "$(bedtime_snapshot_file)" ]]; then
          [[ "$(cat "$(bedtime_snapshot_file)")" == "${marker} enabled - - - -" ]] || return 2
          echo retained
        else
          echo cleared
        fi
        cat "${BEDTIME_AUTO_STATE}"
        { cat "${BEDTIME_LIGHT_LOG}" 2> /dev/null || true; } | awk '/^display:auto enable$/ { count++ } END { print count+0 }'
        return "${status}"
      }

      When call replace_damaged_record "$1"

      The status should eq 1
      The stderr should include 'lumos: Cannot write the session state.'
      The line 1 of output should eq "$2"
      The line 2 of output should eq "$3"
      The line 3 of output should eq "$4"
      The contents of file "$(state_file)" should eq "${damaged_record}"
      The path "${LUMOS_CAFFEINATE_LOG}" should not be exist
    End
  End

  Describe 'when a stored bedtime command has a non-timed kind'
    Parameters
      watch
      run
    End

    It 'keeps the record and restores orphaned brightness on stop'
      spawn_fake_process
      write_session_state "${LUMOS_FAKE_PID} $1 4242 -i"$'\n'bedtime
      write_bedtime_snapshot 123 $((LUMOS_FAKE_NOW + 3600)) enabled - - - -
      echo disabled > "${BEDTIME_AUTO_STATE}"
      mock_kill
      reject_invalid_bedtime() {
        on_bedtime_transfer "${LUMOS_FAKE_PID}" 4242
        read -r owner deadline _ < "$(bedtime_snapshot_file)"
        echo "${owner} ${deadline}"
        command_stop
        cat "${BEDTIME_AUTO_STATE}"
      }

      When call reject_invalid_bedtime

      The status should be success
      The line 1 of output should eq "123 $((LUMOS_FAKE_NOW + 3600))"
      The line 2 of output should eq 'Lumos inactive'
      The line 3 of output should eq 'enabled'
      The path "$(state_file)" should be file
      The path "$(bedtime_snapshot_file)" should not be exist
      The path "${LUMOS_KILL_LOG}" should not be exist
    End
  End

End
