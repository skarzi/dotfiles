# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/bedtime/spec_helper.sh"

Describe 'restore_bedtime_snapshot'
  BeforeEach 'setup_bedtime_start_test'
  AfterEach 'teardown_bedtime_start_test'
  It 'restores keyboard, display and automatic brightness in that order'
    restore_and_report_order() {
      on_bedtime_start 123 "$((LUMOS_FAKE_NOW + 3600))"
      : > "${BEDTIME_LIGHT_LOG}"
      on_bedtime_end stopped 123 "$((LUMOS_FAKE_NOW + 3600))"
      cat "${BEDTIME_LIGHT_LOG}"
    }

    When call restore_and_report_order

    The status should be success
    The line 1 of output should eq 'keyboard:get'
    The line 2 of output should eq 'keyboard:set 0.3750'
    The line 3 of output should eq 'display:get'
    The line 4 of output should eq 'display:set 0.6250'
    The line 5 of output should eq 'display:auto enable'
    The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq '0.6250'
    The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq '0.3750'
    The path "$(bedtime_snapshot_file)" should not be exist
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
    The line 2 of output should eq 'display:auto enable'
    The lines of output should eq 2
    The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq '0.0001'
    The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq '0'
    The path "$(bedtime_snapshot_file)" should not be exist
  End

  Describe 'when an originally zero level becomes unreadable'
    Parameters
      keyboard display 0.6250
      display keyboard 0.3750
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
      The line 1 of output should eq "$2:get"
      The line 2 of output should eq "$2:set $3"
      The line 3 of output should eq 'display:auto enable'
      The lines of output should eq 3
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
      printf '%s\n%s' '123 456 enabled 0.6250 0.3750' "$1" > "$(bedtime_snapshot_file)"
      echo 0 > "${BEDTIME_DISPLAY_LEVEL}"
      echo 0 > "${BEDTIME_KEYBOARD_LEVEL}"
      echo disabled > "${BEDTIME_AUTO_STATE}"
      export BEDTIME_FAIL_DISPLAY_GET_FILE="${LUMOS_TEST_DIRECTORY}/reject-display"
      touch "${BEDTIME_FAIL_DISPLAY_GET_FILE}"
      resume_after_torn_checkpoint() {
        if restore_bedtime_snapshot 123 456; then return 1; fi
        rm -f "${BEDTIME_FAIL_DISPLAY_GET_FILE}"
        restore_bedtime_snapshot 123 456
        cat "${BEDTIME_LIGHT_LOG}"
      }

      When call resume_after_torn_checkpoint

      The status should be success
      The stderr should include 'Could not read the display brightness'
      The line 1 of output should eq 'display:get'
      The line 2 of output should eq 'display:get'
      The line 3 of output should eq 'display:set 0.6250'
      The line 4 of output should eq 'display:auto enable'
      The lines of output should eq 4
      The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq 0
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
      header='123 456 enabled 0.6250 0.0000'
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
      The line 2 of output should eq 'display:get'
      The line 3 of output should eq 'display:set 0.6250'
      The line 4 of output should eq 'display:auto enable'
      The lines of output should eq 4
      The contents of file "${BEDTIME_AUTO_STATE}" should eq enabled
      The path "$(bedtime_snapshot_file)" should not be exist
    End
  End

  Describe 'when the restoration history is impossible'
    Parameters
      'enabled 0.8 0.6' 3
      'enabled 0.8 0.6' $'1\n3'
      'enabled 0.8 0.6' $'\n2'
      'enabled 0.8 0.6' $'1\n2\n1'
      'enabled - 0.6' 2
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

  Describe 'when the restoration history already resolves every saved level'
    Parameters
      'enabled 0.8 0.6' $'1\n1\n2'
      'enabled 0.8 0.6' $'1\n2'
      'enabled - 0.6' $'\n1'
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
    snapshot="123 456 enabled - 0.6"
    printf '%s\n\n1\n\n3\n' "${snapshot}" > "$(bedtime_snapshot_file)"

    When call on_bedtime_end expired 123 456

    The status should be success
    The path "$(bedtime_snapshot_file)" should not be exist
    The path "${BEDTIME_LIGHT_LOG}" should not be exist
  End

  Describe 'when display restoration fails after keyboard is resolved'
    Parameters
      GET read
      SET restore
    End

    It 'resumes at the failed level and ignores later keyboard changes'
      fault="${LUMOS_TEST_DIRECTORY}/reject-display"
      export "BEDTIME_FAIL_DISPLAY_${1}_FILE=${fault}"
      restore_display_on_next_stop() {
        local deadline=$((LUMOS_FAKE_NOW + 3600))
        on_bedtime_start 123 "${deadline}"
        touch "${fault}"
        if restore_bedtime_snapshot 123 "${deadline}"; then return 1; fi
        [[ "$(cat "${BEDTIME_AUTO_STATE}")" == disabled && "$(cat "${BEDTIME_KEYBOARD_LEVEL}")" == 0.3750 ]] || return 1
        [[ -f "$(bedtime_snapshot_file)" ]] || return 1
        echo 0 > "${BEDTIME_KEYBOARD_LEVEL}"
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
      The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq '0'
      The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq '0.6250'
      The path "$(bedtime_snapshot_file)" should not be exist
    End
  End

  It 're-enables automatic brightness and clears matching ownership'
    write_bedtime_snapshot 123 456 enabled - -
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
    write_bedtime_snapshot 123 456 enabled - -
    export BEDTIME_FAIL_AUTO_ENABLE=true

    When call restore_bedtime_snapshot 123 456

    The status should be failure
    The stderr should include 'lumos: Could not re-enable automatic brightness.'
    The contents of file "$(bedtime_snapshot_file)" should eq '123 456 enabled - -'
  End

End
