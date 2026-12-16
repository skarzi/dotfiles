# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/bedtime/spec_helper.sh"

Describe 'on_bedtime_transfer'
  BeforeEach 'setup_bedtime_start_test'
  AfterEach 'teardown_bedtime_start_test'
  It 'preserves independently completed keyboard checkpoints when adjusting'
    use_live_caffeinate
    start_session_end_worker() { :; }
    transfer_completed_checkpoints() {
      local old_pid new_pid deadline
      start_caffeinate
      old_pid="${LUMOS_FAKE_PID}"
      deadline=$((LUMOS_FAKE_NOW + 3600))
      write_session_state "${old_pid} timed ${deadline} -i"$'\n'bedtime
      printf '%s\n\n2\n\n3\n' "${old_pid} ${deadline} enabled 0.6250 0.3750 enabled 42" > "$(bedtime_snapshot_file)"
      command_adjust 30m > /dev/null
      read -r new_pid _ deadline _ < "$(state_file)"
      [[ "${new_pid}" != "${old_pid}" ]] || return 1
      echo "owner=${new_pid} ${deadline}"
      cat "$(bedtime_snapshot_file)"
    }

    When call transfer_completed_checkpoints

    The status should be success
    The line 1 of output should match pattern 'owner=[1-9]* 1791603000'
    The line 2 of output should match pattern '[1-9]* 1791603000 enabled 0.6250 0.3750 enabled 42'
    The line 3 of output should eq '2'
    The line 4 of output should eq '3'
    The lines of output should eq 4
    The path "${BEDTIME_LIGHT_LOG}" should not be exist
  End

  It 'keeps darkness after a failed transfer and restores on stop'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i"$'\n'bedtime
    write_bedtime_snapshot 123 $((LUMOS_FAKE_NOW + 1800)) enabled - - - -
    echo disabled > "${BEDTIME_AUTO_STATE}"
    write_bedtime_snapshot() { return 1; }
    transfer_and_retry_restore() {
      on_bedtime_transfer "${LUMOS_FAKE_PID}" $((LUMOS_FAKE_NOW + 3600)) 123 $((LUMOS_FAKE_NOW + 1800))
      on_bedtime_end replaced 123 $((LUMOS_FAKE_NOW + 1800))
      read -r owner _ < "$(bedtime_snapshot_file)"
      echo "${owner}"
      cat "${BEDTIME_AUTO_STATE}"
      command_stop
      cat "${BEDTIME_AUTO_STATE}"
    }

    When call transfer_and_retry_restore

    The status should be success
    The stderr should include 'Could not transfer bedtime brightness ownership'
    The line 1 of output should eq '123'
    The line 2 of output should eq 'disabled'
    The line 3 of output should eq 'Lumos stopped'
    The line 4 of output should eq 'enabled'
    The path "$(bedtime_snapshot_file)" should not be exist
  End

  It 'rejects a stale predecessor deadline before transferring ownership'
    spawn_fake_process
    deadline=$((LUMOS_FAKE_NOW + 3600))
    write_session_state "${LUMOS_FAKE_PID} timed ${deadline} -i" bedtime
    write_bedtime_snapshot 123 456 enabled 0.6250 0.3750 enabled 42

    When call on_bedtime_transfer "${LUMOS_FAKE_PID}" "${deadline}" 123 455

    The status should be failure
    The contents of file "$(bedtime_snapshot_file)" should eq '123 456 enabled 0.6250 0.3750 enabled 42'
    The path "${BEDTIME_LIGHT_LOG}" should not be exist
  End

  Describe 'when bedtime continues in a new generation'
    Parameters
      adjust 0.1250
      repeat 0
    End

    It 'retains the original snapshot when adjusting or repeating bedtime'
      use_live_caffeinate
      start_session_end_worker() { :; }
      continue_bedtime() {
        local previous_pid new_pid deadline state_file_content
        command_bedtime 1h > /dev/null
        read -r previous_pid _ < "$(bedtime_snapshot_file)"
        echo 0.1250 > "${BEDTIME_DISPLAY_LEVEL}"
        : > "${BEDTIME_LIGHT_LOG}"
        if [[ "$1" == adjust ]]; then command_adjust 30m > /dev/null; else command_bedtime 2h > /dev/null; fi
        read -r new_pid _ deadline _ < "$(state_file)"
        [[ "${new_pid}" != "${previous_pid}" ]] || return 1
        state_file_content="$(cat "$(bedtime_snapshot_file)")"
        [[ "${state_file_content}" == "${new_pid} ${deadline} enabled 0.6250 0.3750 enabled 42" ]] || return 1
        [[ "$(cat "${BEDTIME_DISPLAY_LEVEL}")" == "$2" ]] || return 1
        if [[ "$1" == adjust ]]; then [[ ! -s "${BEDTIME_LIGHT_LOG}" ]] || return 1; fi
        [[ "$(cat "${BEDTIME_AUTO_STATE}")" == disabled ]] || return 1
        [[ "$(cat "${BEDTIME_KEYBOARD_AUTO}")" == disabled ]] || return 1
        command_stop
      }

      When call continue_bedtime "$1" "$2"

      The status should be success
      The output should eq 'Lumos stopped'
      The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq '0.3750'
      The contents of file "${BEDTIME_KEYBOARD_AUTO}" should eq enabled
      The contents of file "${BEDTIME_AUTO_STATE}" should eq enabled
      The path "$(bedtime_snapshot_file)" should not be exist
    End
  End

  Describe 'when a previous stop restored one device'
    Parameters
      keyboard display 0.6250 BEDTIME_FAIL_DISPLAY_GET
      display keyboard 0.3750 BEDTIME_FAIL_KEYBOARD_GET
    End

    It 'repeats bedtime and restores only the pending device'
      use_live_caffeinate
      start_session_end_worker() { :; }
      flock_descriptor() { [[ "$1" == 200 ]]; }
      if [[ "$1" == keyboard ]]; then
        recovered_level="${BEDTIME_KEYBOARD_LEVEL}" recovered_auto="${BEDTIME_KEYBOARD_AUTO}"
        pending_level="${BEDTIME_DISPLAY_LEVEL}" pending_auto="${BEDTIME_AUTO_STATE}"
      else
        recovered_level="${BEDTIME_DISPLAY_LEVEL}" recovered_auto="${BEDTIME_AUTO_STATE}"
        pending_level="${BEDTIME_KEYBOARD_LEVEL}" pending_auto="${BEDTIME_KEYBOARD_AUTO}"
      fi
      repeat_after_partial_cleanup() {
        local fault="${1}"
        command_bedtime 1h > /dev/null || return 1
        export "${fault}=true"
        command_stop > /dev/null || return 1
        unset "${fault}"
        [[ -f "$(bedtime_snapshot_file)" && "$(cat "${pending_level}")" == 0 ]] || return 1
        [[ "$(cat "${recovered_auto}")" == enabled ]] || return 1
        echo 0.1250 > "${recovered_level}"
        echo disabled > "${recovered_auto}"
        echo 0.2500 > "${pending_level}"
        : > "${BEDTIME_LIGHT_LOG}"
        command_bedtime 2h > /dev/null || return 1
        [[ "$(cat "${pending_level}")" == 0 ]] || return 1
        command_stop || return 1
        cat "${BEDTIME_LIGHT_LOG}"
      }

      When call repeat_after_partial_cleanup "$4"

      The status should be success
      The stderr should eq "lumos: Could not read the $2 brightness for restoration."
      The output should include 'Lumos stopped'
      The output should not include "$1:"
      The contents of file "${recovered_level}" should eq 0.1250
      The contents of file "${recovered_auto}" should eq disabled
      The contents of file "${pending_level}" should eq "$3"
      The contents of file "${pending_auto}" should eq enabled
      The path "$(bedtime_snapshot_file)" should not be exist
    End
  End

  It 'keeps automatic brightness disabled through a fresh bedtime handoff'
    use_live_caffeinate
    start_caffeinate
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 300)) -i"$'\n'bedtime
    write_bedtime_snapshot "${LUMOS_FAKE_PID}" $((LUMOS_FAKE_NOW + 300)) enabled - - - -
    echo disabled > "${BEDTIME_AUTO_STATE}"
    mock_kill
    start_session_end_worker() { :; }
    replace_bedtime_and_report() {
      local state_pid owner
      command_bedtime 1h
      read -r state_pid _ < "$(state_file)"
      read -r owner _ < "$(bedtime_snapshot_file)"
      [[ "${state_pid}" == "${owner}" ]] && echo 'ownership transferred'
      cat "${BEDTIME_LIGHT_LOG}"
    }

    When call replace_bedtime_and_report

    The status should be success
    The output should include 'ownership transferred'
    The output should not include 'display:auto enable'
    The contents of file "${BEDTIME_AUTO_STATE}" should eq disabled
  End

  It 'ignores an old generation when a newer deadline owns the same PID'
    write_bedtime_snapshot 123 $((LUMOS_FAKE_NOW + 3600)) enabled - - - -
    echo disabled > "${BEDTIME_AUTO_STATE}"

    When call on_bedtime_end expired 123 "$((LUMOS_FAKE_NOW - 1))"

    The status should be success
    The path "${BEDTIME_LIGHT_LOG}" should not be exist
    The contents of file "$(bedtime_snapshot_file)" should eq "123 $((LUMOS_FAKE_NOW + 3600)) enabled - - - -"
    The contents of file "${BEDTIME_AUTO_STATE}" should eq disabled
  End

End
