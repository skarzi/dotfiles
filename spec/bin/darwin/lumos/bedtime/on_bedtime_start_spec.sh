# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/bedtime/spec_helper.sh"

Describe 'on_bedtime_start'
  BeforeEach 'setup_bedtime_start_test'
  AfterEach 'teardown_bedtime_start_test'
  It 'captures and dims both lights when no snapshot exists even after prior restoration'
    bedtime_completed=$'1\n2\n3\n4'

    When call bedtime_and_report

    The status should be success
    The line 1 of output should eq 'display:auto get'
    The line 2 of output should eq 'display:get'
    The line 3 of output should eq 'keyboard:bedtime get'
    The line 4 of output should eq 'display:auto disable'
    The line 5 of output should eq 'display:set 0'
    The line 6 of output should eq 'keyboard:bedtime set 42 0'
    The line 7 of output should eq "owner=123 $((LUMOS_FAKE_NOW + 3600)) enabled 0.6250 0.3750 enabled 42"
    The contents of file "${BEDTIME_AUTO_STATE}" should eq disabled
    The contents of file "${BEDTIME_KEYBOARD_AUTO}" should eq disabled
  End

  It 'records an already-disabled preference and dims the numeric levels'
    echo disabled > "${BEDTIME_AUTO_STATE}"
    echo disabled > "${BEDTIME_KEYBOARD_AUTO}"

    When call bedtime_and_report

    The status should be success
    The line 1 of output should eq 'display:auto get'
    The line 4 of output should eq 'display:set 0'
    The line 5 of output should eq 'keyboard:bedtime set 42 0'
    The line 6 of output should eq "owner=123 $((LUMOS_FAKE_NOW + 3600)) disabled 0.6250 0.3750 disabled 42"
  End

  It 'reports a failed automatic-brightness read and still dims the lights'
    export BEDTIME_FAIL_AUTO_GET=true

    When call bedtime_and_report

    The status should be success
    The stderr should include 'lumos: Could not read automatic brightness; it was left unchanged.'
    The output should include 'display:set 0'
    The output should include 'keyboard:bedtime set 42 0'
    The output should include "owner=123 $((LUMOS_FAKE_NOW + 3600)) - 0.6250 0.3750 enabled 42"
  End

  It 'keeps cleanup ownership when disabling automatic brightness is ambiguous'
    export BEDTIME_FAIL_AUTO_DISABLE=true

    When call bedtime_and_report

    The status should be success
    The stderr should include 'lumos: Could not confirm automatic brightness was disabled; cleanup will still re-enable it.'
    The output should include 'display:auto disable'
    The output should include 'display:set 0'
    The output should include 'owner=123'
    The contents of file "${BEDTIME_AUTO_STATE}" should eq disabled
  End

  It 'retries disabling automatic brightness on a repeated bedtime'
    export BEDTIME_REJECT_AUTO_DISABLE=true
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i" bedtime
    on_bedtime_start "${LUMOS_FAKE_PID}" $((LUMOS_FAKE_NOW + 3600)) 2> /dev/null
    unset BEDTIME_REJECT_AUTO_DISABLE
    : > "${BEDTIME_LIGHT_LOG}"

    When call bedtime_and_report "${LUMOS_FAKE_PID}"

    The status should be success
    The output should include 'display:auto disable'
    The contents of file "${BEDTIME_AUTO_STATE}" should eq disabled
    The contents of file "$(bedtime_snapshot_file)" should eq "${LUMOS_FAKE_PID} $((LUMOS_FAKE_NOW + 3600)) enabled 0.6250 0.3750 enabled 42"
  End

  It 'adopts a single snapshot read before dimming for the successor'
    spawn_fake_process
    deadline=$((LUMOS_FAKE_NOW + 3600))
    write_session_state "${LUMOS_FAKE_PID} timed ${deadline} -i" bedtime
    write_bedtime_snapshot 123 456 enabled 0.6250 0.3750 enabled 42
    fields_definition="$(declare -f read_bedtime_snapshot_fields)"
    eval "read_original_fields${fields_definition#read_bedtime_snapshot_fields}"
    read_bedtime_snapshot_fields() {
      echo 'read snapshot'
      read_original_fields "${@}"
    }

    When call bedtime_and_report "${LUMOS_FAKE_PID}"

    The status should be success
    The line 1 of output should eq 'read snapshot'
    The line 2 of output should eq 'display:auto disable'
    The line 3 of output should eq 'display:set 0'
    The line 4 of output should eq 'keyboard:bedtime set 42 0'
    The line 5 of output should eq "owner=${LUMOS_FAKE_PID} ${deadline} enabled 0.6250 0.3750 enabled 42"
  End

  It 'leaves the previous snapshot and lights untouched when adoption cannot publish'
    spawn_fake_process
    deadline=$((LUMOS_FAKE_NOW + 3600))
    write_session_state "${LUMOS_FAKE_PID} timed ${deadline} -i" bedtime
    write_bedtime_snapshot 123 456 enabled 0.6250 0.3750 enabled 42 $'2\n3'
    snapshot="$(bedtime_snapshot_file)"
    backup="${LUMOS_TEST_DIRECTORY}/original-snapshot"
    cp "${snapshot}" "${backup}"
    touch "${snapshot}.${$}"
    repeat_with_failed_publication() {
      on_bedtime_start "${LUMOS_FAKE_PID}" "${deadline}"
      cmp -s "${backup}" "${snapshot}"
    }

    When run strict repeat_with_failed_publication

    The status should be success
    The stderr should eq 'lumos: Could not transfer bedtime brightness ownership; it will be restored.'
    The path "${BEDTIME_LIGHT_LOG}" should not be exist
  End

  It 'reports display and keyboard dimming failures without failing bedtime'
    export BEDTIME_FAIL_DISPLAY=true BEDTIME_FAIL_KEYBOARD=true

    When call bedtime_and_report

    The status should be success
    The stderr should include 'lumos: Could not dim the display.'
    The stderr should include 'lumos: Could not dim the keyboard.'
    The output should include 'owner=123'
  End

  It 'leaves all brightness unchanged when the existing snapshot path is unusable'
    mkdir "$(bedtime_snapshot_file)"

    When call bedtime_and_report

    The status should be success
    The stderr should include 'lumos: Could not read the bedtime brightness snapshot; brightness was left unchanged.'
    The output should not include 'display:auto disable'
    The output should not include 'display:set 0'
    The output should not include 'keyboard:bedtime set 42 0'
    The contents of file "${BEDTIME_AUTO_STATE}" should eq enabled
  End

  It 'still dims the keyboard when the display level is unreadable'
    export BEDTIME_FAIL_DISPLAY_GET=true

    When call bedtime_and_report

    The status should be success
    The stderr should include 'Could not read the display brightness'
    The output should not include 'display:set 0'
    The output should include 'keyboard:bedtime set 42 0'
    The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq 0.6250
  End

  Describe 'when a required keyboard setting is unreadable or invalid'
    Parameters
      BEDTIME_FAIL_KEYBOARD_GET=true
      BEDTIME_FAIL_KEYBOARD_AUTO_GET=true
      BEDTIME_KEYBOARD_ID=18446744073709551616
    End

    It 'warns once and dims only the display even when bedtime repeats'
      export "$1"
      spawn_fake_process
      write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 3600)) -i" bedtime
      repeat_without_keyboard() {
        bedtime_and_report "${LUMOS_FAKE_PID}"
        on_bedtime_start "${LUMOS_FAKE_PID}" "$((LUMOS_FAKE_NOW + 3600))"
      }

      When call repeat_without_keyboard

      The status should be success
      The stderr should eq 'lumos: Could not save restorable keyboard brightness settings; the keyboard was left unchanged.'
      The output should not include 'keyboard:bedtime set'
      The output should include 'display:set 0'
      The output should include "owner=${LUMOS_FAKE_PID} $((LUMOS_FAKE_NOW + 3600)) enabled 0.6250 - - -"
      The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq 0.3750
      The contents of file "${BEDTIME_KEYBOARD_AUTO}" should eq enabled
    End
  End

End
