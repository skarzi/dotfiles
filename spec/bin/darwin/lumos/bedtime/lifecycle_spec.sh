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

  It 'waits for the surviving dimmer before a competing stop restores the lights'
    use_live_caffeinate
    fixture_pid_file="${LUMOS_TEST_DIRECTORY}/fixture-pid"
    start_session_end_worker() {
      printf '%s\n' "${LUMOS_FAKE_PID}" > "${fixture_pid_file}"
    }
    export BEDTIME_HOLD_KEYBOARD_SET_FILE="${LUMOS_TEST_DIRECTORY}/hold-setter"
    touch "${BEDTIME_HOLD_KEYBOARD_SET_FILE}"
    lock_definition="$(declare -f flock_descriptor)"
    eval "flock_original${lock_definition#flock_descriptor}"
    stop_after_killing_launcher() {
      local launcher stopper published_pid launcher_status=0 status=0
      local stop_ready="${LUMOS_TEST_DIRECTORY}/stop-ready"
      command_bedtime 1h > /dev/null &
      launcher=$!
      if ! wait_for_bedtime_test_file "${BEDTIME_HOLD_KEYBOARD_SET_FILE}.ready" \
        || ! read -r LUMOS_FAKE_PID < "${fixture_pid_file}" \
        || ! read -r published_pid _ < "$(state_file)" \
        || [[ -z "${LUMOS_FAKE_PID}" || "${published_pid}" != "${LUMOS_FAKE_PID}" ]] \
        || ! command kill -KILL "${launcher}"; then
        rm -f "${BEDTIME_HOLD_KEYBOARD_SET_FILE}"
        wait "${launcher}" 2> /dev/null || true
        if [[ -f "${fixture_pid_file}" ]]; then
          read -r LUMOS_FAKE_PID < "${fixture_pid_file}" || true
        fi
        return 1
      fi
      wait "${launcher}" 2> /dev/null || launcher_status=$?
      if ((launcher_status != 137)); then
        rm -f "${BEDTIME_HOLD_KEYBOARD_SET_FILE}"
        return 1
      fi
      (
        flock_descriptor() {
          if flock_original "${1}" 6; then
            echo available
            touch "${stop_ready}"
            return 0
          fi
          echo blocked
          touch "${stop_ready}"
          flock_original "${@}"
        }
        command_stop
      ) > "${LUMOS_TEST_DIRECTORY}/stop-output" &
      stopper=$!
      wait_for_bedtime_test_file "${stop_ready}" || status=1
      tail -n 1 "${BEDTIME_LIGHT_LOG}"
      rm -f "${BEDTIME_HOLD_KEYBOARD_SET_FILE}"
      wait "${stopper}" || status=1
      cat "${LUMOS_TEST_DIRECTORY}/stop-output"
      return "${status}"
    }

    When call stop_after_killing_launcher

    The status should be success
    The line 1 of output should eq 'keyboard:bedtime set 42 0'
    The line 2 of output should eq 'blocked'
    The line 3 of output should eq 'Lumos stopped'
    The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq 0.6250
    The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq 0.3750
    The contents of file "${BEDTIME_AUTO_STATE}" should eq enabled
    The contents of file "${BEDTIME_KEYBOARD_AUTO}" should eq enabled
    The path "$(state_file)" should not be exist
    The path "$(bedtime_snapshot_file)" should not be exist
  End

  It 'keeps a successor dark when a failed restore wakes up and restores once on stop'
    use_live_caffeinate
    start_session_end_worker() { :; }
    restore_fault="${LUMOS_TEST_DIRECTORY}/reject-light-reads"
    export BEDTIME_FAIL_DISPLAY_GET_FILE="${restore_fault}" BEDTIME_FAIL_KEYBOARD_GET_FILE="${restore_fault}"
    fields_definition="$(declare -f read_bedtime_snapshot_fields)"
    eval "read_original_fields${fields_definition#read_bedtime_snapshot_fields}"
    read_bedtime_snapshot_fields() {
      read_original_fields "${@}" || return 1
      if [[ -f "${LUMOS_TEST_DIRECTORY}/wake-retry" ]]; then
        printf '%s %s\n' "${bedtime_pid}" "${bedtime_deadline}" > "${LUMOS_TEST_DIRECTORY}/retry-owner"
      fi
    }
    sleep() {
      if [[ "${1}" == 30 ]]; then
        [[ ! -e "${LUMOS_TEST_DIRECTORY}/retry-sleeping" ]] || return 1
        touch "${LUMOS_TEST_DIRECTORY}/retry-sleeping"
        wait_for_bedtime_test_file "${LUMOS_TEST_DIRECTORY}/wake-retry"
      else
        /bin/sleep "${@}"
      fi
    }
    replace_while_restoration_sleeps() {
      local old_worker old_pid new_pid deadline snapshot
      snapshot="$(bedtime_snapshot_file)"
      command_bedtime 1h > /dev/null || return 1
      old_pid="${LUMOS_FAKE_PID}"
      touch "${restore_fault}"
      command_stop > /dev/null || return 1
      old_worker=$!
      wait_for_bedtime_test_file "${LUMOS_TEST_DIRECTORY}/retry-sleeping" || return 1

      command_bedtime 2h > /dev/null || return 1
      read -r new_pid _ deadline _ < "$(state_file)"
      [[ "${new_pid}" != "${old_pid}" && "${deadline}" == "$((LUMOS_FAKE_NOW + 7200))" ]] || return 1
      [[ "$(cat "${snapshot}")" == "${new_pid} ${deadline} enabled 0.6250 0.3750 enabled 42" ]] || return 1
      cp "${snapshot}" "${LUMOS_TEST_DIRECTORY}/successor-snapshot"
      : > "${BEDTIME_LIGHT_LOG}"
      rm -f "${restore_fault}"
      touch "${LUMOS_TEST_DIRECTORY}/wake-retry"
      wait "${old_worker}" || return 1
      [[ "$(cat "${LUMOS_TEST_DIRECTORY}/retry-owner")" == "${new_pid} ${deadline}" \
        && ! -s "${BEDTIME_LIGHT_LOG}" ]] || return 1
      cmp -s "${snapshot}" "${LUMOS_TEST_DIRECTORY}/successor-snapshot" || return 1
      [[ "$(cat "${BEDTIME_DISPLAY_LEVEL}")" == 0 && "$(cat "${BEDTIME_KEYBOARD_LEVEL}")" == 0 ]] || return 1
      [[ "$(cat "${BEDTIME_AUTO_STATE}")" == disabled && "$(cat "${BEDTIME_KEYBOARD_AUTO}")" == disabled ]] || return 1
      command_stop || return 1
      cat "${BEDTIME_LIGHT_LOG}"
    }

    When call replace_while_restoration_sleeps

    The status should be success
    The line 1 of stderr should include 'Could not read the display brightness for restoration.'
    The line 2 of stderr should include 'Could not read the keyboard brightness for restoration.'
    The lines of stderr should eq 2
    The line 1 of output should eq 'Lumos stopped'
    The line 2 of output should eq 'display:get'
    The line 3 of output should eq 'display:set 0.6250'
    The line 4 of output should eq 'keyboard:bedtime get 42'
    The line 5 of output should eq 'keyboard:bedtime set 42 0.3750'
    The line 6 of output should eq 'keyboard:bedtime auto 42 enabled'
    The line 7 of output should eq 'display:auto enable'
    The lines of output should eq 7
    The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq 0.6250
    The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq 0.3750
    The contents of file "${BEDTIME_AUTO_STATE}" should eq enabled
    The contents of file "${BEDTIME_KEYBOARD_AUTO}" should eq enabled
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
