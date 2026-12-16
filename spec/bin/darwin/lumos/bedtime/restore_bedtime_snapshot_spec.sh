# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/bedtime/spec_helper.sh"

Describe 'restore_bedtime_snapshot'
  BeforeEach 'setup_bedtime_start_test'
  AfterEach 'teardown_bedtime_start_test'
  It 'restores display and keyboard levels before either automatic mode'
    restore_and_report_order() {
      on_bedtime_start 123 "$((LUMOS_FAKE_NOW + 3600))"
      : > "${BEDTIME_LIGHT_LOG}"
      on_bedtime_end stopped 123 "$((LUMOS_FAKE_NOW + 3600))"
      cat "${BEDTIME_LIGHT_LOG}"
    }

    When call restore_and_report_order

    The status should be success
    The line 1 of output should eq 'display:get'
    The line 2 of output should eq 'display:set 0.6250'
    The line 3 of output should eq 'keyboard:bedtime get 42'
    The line 4 of output should eq 'keyboard:bedtime set 42 0.3750'
    The line 5 of output should eq 'keyboard:bedtime auto 42 enabled'
    The line 6 of output should eq 'display:auto enable'
    The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq '0.6250'
    The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq '0.3750'
    The contents of file "${BEDTIME_KEYBOARD_AUTO}" should eq enabled
    The path "$(bedtime_snapshot_file)" should not be exist
  End

  It 'restores keyboard mode when dimming changed it before reporting failure'
    export BEDTIME_FAIL_KEYBOARD=true
    restore_after_failed_dimming() {
      local deadline=$((LUMOS_FAKE_NOW + 3600))
      on_bedtime_start 123 "${deadline}"
      [[ "$(cat "${BEDTIME_KEYBOARD_AUTO}")" == disabled ]] || return 1
      : > "${BEDTIME_LIGHT_LOG}"
      restore_bedtime_snapshot 123 "${deadline}" || return 1
      cat "${BEDTIME_LIGHT_LOG}"
    }

    When call restore_after_failed_dimming

    The status should be success
    The stderr should eq 'lumos: Could not dim the keyboard.'
    The output should include 'keyboard:bedtime auto 42 enabled'
    The output should not include 'keyboard:bedtime set'
    The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq 0.3750
    The contents of file "${BEDTIME_KEYBOARD_AUTO}" should eq enabled
    The path "$(bedtime_snapshot_file)" should not be exist
  End

  It 'restores display auto once while keyboard mode remains pending'
    retry_keyboard_mode() {
      local deadline=$((LUMOS_FAKE_NOW + 3600))
      on_bedtime_start 123 "${deadline}"
      export BEDTIME_FAIL_KEYBOARD_AUTO_RESTORE=true
      if restore_bedtime_snapshot 123 "${deadline}"; then return 1; fi
      [[ "$(cat "${BEDTIME_DISPLAY_LEVEL}") $(cat "${BEDTIME_KEYBOARD_LEVEL}")" == '0.6250 0.3750' ]] || return 1
      [[ "$(cat "${BEDTIME_AUTO_STATE}")" == enabled ]] || return 1
      [[ "$(cat "$(bedtime_snapshot_file)")" == "123 ${deadline} enabled 0.6250 0.3750 enabled 42"$'\n\n1\n\n2\n\n4' ]] || return 1
      echo 0 > "${BEDTIME_KEYBOARD_LEVEL}"
      unset BEDTIME_FAIL_KEYBOARD_AUTO_RESTORE
      : > "${BEDTIME_LIGHT_LOG}"
      restore_bedtime_snapshot 123 "${deadline}" || return 1
      cat "${BEDTIME_LIGHT_LOG}"
    }

    When call retry_keyboard_mode

    The status should be success
    The stderr should eq 'lumos: Could not restore keyboard automatic brightness.'
    The line 1 of output should eq 'keyboard:bedtime auto 42 enabled'
    The lines of output should eq 1
    The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq 0
    The contents of file "${BEDTIME_KEYBOARD_AUTO}" should eq enabled
    The path "$(bedtime_snapshot_file)" should not be exist
  End

  Describe 'when the saved keyboard can no longer be read'
    Parameters
      BEDTIME_KEYBOARD_ID=43
      BEDTIME_FAIL_KEYBOARD_AUTO_GET=true
    End

    It 'restores the display and leaves keyboard cleanup pending'
      deadline=$((LUMOS_FAKE_NOW + 3600))
      on_bedtime_start 123 "${deadline}"
      : > "${BEDTIME_LIGHT_LOG}"
      export "$1"

      When call restore_bedtime_snapshot 123 "${deadline}"

      The status should be failure
      The stderr should eq 'lumos: Could not read the keyboard brightness for restoration.'
      The contents of file "${BEDTIME_LIGHT_LOG}" should eq $'display:get\ndisplay:set 0.6250\nkeyboard:bedtime get 42\ndisplay:auto enable'
      The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq 0.6250
      The contents of file "${BEDTIME_AUTO_STATE}" should eq enabled
      The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq 0
      The contents of file "${BEDTIME_KEYBOARD_AUTO}" should eq disabled
      The contents of file "$(bedtime_snapshot_file)" should eq "123 ${deadline} enabled 0.6250 0.3750 enabled 42"$'\n\n1\n\n4'
    End
  End

  It 'keeps a nonzero manual change and an originally zero level'
    echo 0.0000 > "${BEDTIME_KEYBOARD_LEVEL}"
    keep_manual_change_and_zero() {
      on_bedtime_start 123 "$((LUMOS_FAKE_NOW + 3600))"
      echo 0.0001 > "${BEDTIME_DISPLAY_LEVEL}"
      : > "${BEDTIME_LIGHT_LOG}"
      on_bedtime_end stopped 123 "$((LUMOS_FAKE_NOW + 3600))"
      cat "${BEDTIME_LIGHT_LOG}"
    }

    When call keep_manual_change_and_zero

    The status should be success
    The line 1 of output should eq 'display:get'
    The line 2 of output should eq 'keyboard:bedtime auto 42 enabled'
    The line 3 of output should eq 'display:auto enable'
    The lines of output should eq 3
    The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq '0.0001'
    The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq '0'
    The path "$(bedtime_snapshot_file)" should not be exist
  End

  Describe 'when an originally zero level becomes unreadable'
    Parameters
      keyboard 'display:get' 'display:set 0.6250'
      display 'keyboard:bedtime get 42' 'keyboard:bedtime set 42 0.3750'
    End

    It 'restores the other level and automatic brightness in order'
      if [[ "$1" == display ]]; then zero_level="${BEDTIME_DISPLAY_LEVEL}"; else zero_level="${BEDTIME_KEYBOARD_LEVEL}"; fi
      echo 0.0000 > "${zero_level}"
      restore_with_unreadable_zero() {
        local deadline=$((LUMOS_FAKE_NOW + 3600))
        on_bedtime_start 123 "${deadline}"
        if [[ "$1" == display ]]; then export BEDTIME_FAIL_DISPLAY_GET=true; else export BEDTIME_FAIL_KEYBOARD_GET=true; fi
        : > "${BEDTIME_LIGHT_LOG}"
        on_bedtime_end stopped 123 "${deadline}"
        cat "${BEDTIME_LIGHT_LOG}"
      }

      When call restore_with_unreadable_zero "$1"

      The status should be success
      The line 1 of output should eq "$2"
      The line 2 of output should eq "$3"
      The line 3 of output should eq 'keyboard:bedtime auto 42 enabled'
      The line 4 of output should eq 'display:auto enable'
      The lines of output should eq 4
      The contents of file "${zero_level}" should eq 0
      The contents of file "${BEDTIME_AUTO_STATE}" should eq enabled
      The path "$(bedtime_snapshot_file)" should not be exist
    End
  End

  Describe 'when a valid checkpoint loses its final newline'
    Parameters
      $'\n1'
      $'1\n\n1'
    End

    It 'finishes the checkpoint and resumes after a later transient failure'
      printf '%s\n%s' '123 456 enabled 0.6250 0.3750 enabled 42' "$1" > "$(bedtime_snapshot_file)"
      echo 0 > "${BEDTIME_DISPLAY_LEVEL}"
      echo 0 > "${BEDTIME_KEYBOARD_LEVEL}"
      echo disabled > "${BEDTIME_AUTO_STATE}"
      export BEDTIME_FAIL_KEYBOARD_GET=true
      resume_after_torn_checkpoint() {
        if restore_bedtime_snapshot 123 456; then return 1; fi
        unset BEDTIME_FAIL_KEYBOARD_GET
        restore_bedtime_snapshot 123 456
        cat "${BEDTIME_LIGHT_LOG}"
      }

      When call resume_after_torn_checkpoint

      The status should be success
      The stderr should include 'Could not read the keyboard brightness'
      The line 1 of output should eq 'keyboard:bedtime get 42'
      The line 2 of output should eq 'display:auto enable'
      The line 3 of output should eq 'keyboard:bedtime get 42'
      The line 4 of output should eq 'keyboard:bedtime set 42 0.3750'
      The line 5 of output should eq 'keyboard:bedtime auto 42 enabled'
      The lines of output should eq 5
      The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq 0
      The path "$(bedtime_snapshot_file)" should not be exist
    End
  End

  Describe 'when an unterminated tail is invalid'
    Parameters
      $'\n3'
      $'\nword'
      $'1\n2\n\n1'
    End

    It 'preserves the tail and can resume after the history is repaired'
      header='123 456 enabled 0.6250 0.0000 disabled 42'
      printf '%s\n%s' "${header}" "$1" > "$(bedtime_snapshot_file)"
      backup="${LUMOS_TEST_DIRECTORY}/damaged-snapshot"
      cp "$(bedtime_snapshot_file)" "${backup}"
      echo 0 > "${BEDTIME_DISPLAY_LEVEL}"
      echo 0 > "${BEDTIME_KEYBOARD_LEVEL}"
      echo disabled > "${BEDTIME_AUTO_STATE}"
      export BEDTIME_FAIL_DISPLAY_GET_FILE="${LUMOS_TEST_DIRECTORY}/reject-display"
      touch "${BEDTIME_FAIL_DISPLAY_GET_FILE}"
      repair_and_resume() {
        restore_bedtime_snapshot 123 456
        cmp -s "${backup}" "$(bedtime_snapshot_file)" || return 1
        [[ ! -e "${BEDTIME_LIGHT_LOG}" ]] || return 1
        printf '%s\n' "${header}" > "$(bedtime_snapshot_file)"
        if restore_bedtime_snapshot 123 456; then return 1; fi
        rm -f "${BEDTIME_FAIL_DISPLAY_GET_FILE}"
        restore_bedtime_snapshot 123 456
        cat "${BEDTIME_LIGHT_LOG}"
      }

      When call repair_and_resume

      The status should be success
      The stderr should include 'Could not read the display brightness'
      The line 1 of output should eq 'display:get'
      The line 2 of output should eq 'keyboard:bedtime auto 42 disabled'
      The line 3 of output should eq 'display:get'
      The line 4 of output should eq 'display:set 0.6250'
      The line 5 of output should eq 'display:auto enable'
      The lines of output should eq 5
      The contents of file "${BEDTIME_AUTO_STATE}" should eq enabled
      The path "$(bedtime_snapshot_file)" should not be exist
    End
  End

  Describe 'when the restoration history is impossible'
    Parameters
      'enabled 0.8 0.6 disabled 42' 3
      'enabled 0.8 0.6 disabled 42' $'1\n3'
      'enabled 0.8 0.6 disabled 42' $'2\n4'
      'enabled 0.8 0.6 disabled 42' $'1\n2\n1'
      'enabled - 0.6 disabled 42' 1
      'disabled 0.8 0.6 disabled 42' $'1\n4'
    End

    It 'leaves the snapshot and all settings intact'
      snapshot="123 456 $1"$'\n'"$2"
      printf '%s\n' "${snapshot}" > "$(bedtime_snapshot_file)"
      echo 0 > "${BEDTIME_DISPLAY_LEVEL}"
      echo 0 > "${BEDTIME_KEYBOARD_LEVEL}"
      echo disabled > "${BEDTIME_AUTO_STATE}"

      When call on_bedtime_end expired 123 456

      The status should be success
      The stderr should eq 'lumos: Could not read the bedtime brightness snapshot; brightness was left unchanged.'
      The contents of file "$(bedtime_snapshot_file)" should eq "${snapshot}"
      The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq 0
      The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq 0
      The contents of file "${BEDTIME_AUTO_STATE}" should eq disabled
      The path "${BEDTIME_LIGHT_LOG}" should not be exist
    End
  End

  Describe 'when the restoration history already resolves the levels and keyboard mode'
    Parameters
      'enabled 0.8 0.6 disabled 42' $'1\n1\n2\n3'
      'enabled 0.8 0.6 disabled 42' $'1\n2\n3'
      'enabled 0.8 0.6 disabled 42' $'2\n3\n1'
      'enabled - 0.6 disabled 42' $'\n2\n3'
    End

    It 'only re-enables automatic brightness'
      printf '%s\n%s\n' "123 456 $1" "$2" > "$(bedtime_snapshot_file)"
      echo disabled > "${BEDTIME_AUTO_STATE}"
      finish_restoration() {
        on_bedtime_end expired 123 456
        cat "${BEDTIME_LIGHT_LOG}"
      }

      When call finish_restoration

      The status should be success
      The output should eq 'display:auto enable'
      The path "$(bedtime_snapshot_file)" should not be exist
    End
  End

  It 'accepts a checkpoint jump over an absent display level'
    snapshot="123 456 enabled - 0.6 disabled 18446744073709551615"
    printf '%s\n\n2\n\n3\n\n4\n' "${snapshot}" > "$(bedtime_snapshot_file)"

    When call on_bedtime_end expired 123 456

    The status should be success
    The path "$(bedtime_snapshot_file)" should not be exist
    The path "${BEDTIME_LIGHT_LOG}" should not be exist
  End

  Describe 'when reading or writing display brightness fails'
    Parameters
      GET read
      SET restore
    End

    It 'restores the keyboard once and retries only the display'
      fault="${LUMOS_TEST_DIRECTORY}/reject-display"
      export "BEDTIME_FAIL_DISPLAY_${1}_FILE=${fault}"
      restore_display_on_next_stop() {
        local deadline=$((LUMOS_FAKE_NOW + 3600))
        on_bedtime_start 123 "${deadline}"
        touch "${fault}"
        if restore_bedtime_snapshot 123 "${deadline}"; then return 1; fi
        [[ "$(cat "${BEDTIME_AUTO_STATE}")" == disabled && "$(cat "${BEDTIME_KEYBOARD_LEVEL}")" == 0.3750 ]] || return 1
        [[ "$(cat "${BEDTIME_KEYBOARD_AUTO}")" == enabled ]] || return 1
        [[ "$(cat "$(bedtime_snapshot_file)")" == "123 ${deadline} enabled 0.6250 0.3750 enabled 42"$'\n\n2\n\n3' ]] || return 1
        echo 0.1250 > "${BEDTIME_KEYBOARD_LEVEL}"
        rm -f "${fault}"
        : > "${BEDTIME_LIGHT_LOG}"
        command_stop
        cat "${BEDTIME_LIGHT_LOG}"
      }

      When call restore_display_on_next_stop

      The status should be success
      The stderr should include "Could not $2 the display brightness"
      The line 1 of output should eq 'Lumos inactive'
      The line 2 of output should eq 'display:get'
      The line 3 of output should eq 'display:set 0.6250'
      The line 4 of output should eq 'display:auto enable'
      The lines of output should eq 4
      The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq '0.1250'
      The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq '0.6250'
      The path "$(bedtime_snapshot_file)" should not be exist
    End
  End

  It 'stops cleanup if it cannot record a successful restoration'
    on_bedtime_start 123 "$((LUMOS_FAKE_NOW + 3600))"
    : > "${BEDTIME_LIGHT_LOG}"
    record_bedtime_restoration() { return 1; }

    When call restore_bedtime_snapshot 123 "$((LUMOS_FAKE_NOW + 3600))"

    The status should be failure
    The contents of file "${BEDTIME_LIGHT_LOG}" should eq $'display:get\ndisplay:set 0.6250'
    The contents of file "$(bedtime_snapshot_file)" should eq "123 $((LUMOS_FAKE_NOW + 3600)) enabled 0.6250 0.3750 enabled 42"
  End

  It 're-enables automatic brightness and clears matching ownership'
    write_bedtime_snapshot 123 456 enabled - - - -
    restore_and_report() {
      on_bedtime_end expired 123 456
      cat "${BEDTIME_LIGHT_LOG}"
      cat "${BEDTIME_AUTO_STATE}"
      if [[ -e "$(bedtime_snapshot_file)" ]]; then
        echo 'owner=present'
      else
        echo 'owner=absent'
      fi
    }

    When call restore_and_report

    The status should be success
    The line 1 of output should eq 'display:auto enable'
    The line 2 of output should eq 'enabled'
    The line 3 of output should eq 'owner=absent'
  End

  It 'keeps ownership when re-enabling automatic brightness fails'
    write_bedtime_snapshot 123 456 enabled - - - -
    export BEDTIME_FAIL_AUTO_ENABLE=true

    When call restore_bedtime_snapshot 123 456

    The status should be failure
    The stderr should include 'lumos: Could not re-enable automatic brightness.'
    The contents of file "$(bedtime_snapshot_file)" should eq '123 456 enabled - - - -'
  End

End
