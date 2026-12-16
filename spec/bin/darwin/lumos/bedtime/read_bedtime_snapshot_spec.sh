# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/bedtime/spec_helper.sh"

Describe 'read_bedtime_snapshot'
  BeforeEach 'setup_bedtime_start_test'
  AfterEach 'teardown_bedtime_start_test'
  Describe 'when an existing snapshot cannot be opened'
    Parameters
      permission '----------'
      redirection '-rw-------'
    End

    It 'preserves the bytes and mode and continues bedtime in strict mode'
      snapshot="$(bedtime_snapshot_file)"
      backup="${LUMOS_TEST_DIRECTORY}/original-snapshot"
      printf '%s\n' '123 456 enabled 0.6250 0.3750 enabled 42' > "${snapshot}"
      chmod 600 "${snapshot}"
      cp "${snapshot}" "${backup}"
      use_live_caffeinate
      start_session_end_worker() { :; }
      lock_definition="$(declare -f flock_descriptor)"
      eval "flock_original${lock_definition#flock_descriptor}"
      flock_descriptor() {
        if [[ "$1" == 201 ]]; then touch "${LUMOS_TEST_DIRECTORY}/retry-attempted"; fi
        flock_original "$@"
      }
      if [[ "$1" == permission ]]; then
        chmod 000 "${snapshot}"
      else
        fields_definition="$(declare -f read_bedtime_snapshot_fields)"
        eval "read_original_fields${fields_definition#read_bedtime_snapshot_fields}"
        read_bedtime_snapshot_fields() {
          local result=0
          # The production readability check already passed.
          [[ -r "${1}" ]] || return 1
          chmod 000 "${1}"
          read_original_fields "$@" || result=$?
          chmod 600 "${1}"
          return "${result}"
        }
      fi
      exercise_unreadable_snapshot() {
        bedtime_pid=sentinel bedtime_deadline=sentinel
        if read_bedtime_snapshot; then return 1; else [[ "$?" == 2 ]]; fi
        [[ "${bedtime_pid} ${bedtime_deadline}" == 'sentinel sentinel' ]]
        on_bedtime_end expired 123 456
        command_bedtime 1h
        on_bedtime_transfer "${LUMOS_FAKE_PID}" "$((LUMOS_FAKE_NOW + 3600))" 123 456
        ls -ld "${snapshot}" | cut -c1-10
        chmod 600 "${snapshot}"
        cmp -s "${backup}" "${snapshot}"
      }

      When run strict exercise_unreadable_snapshot

      The status should be success
      The stderr should include 'Could not read the bedtime brightness snapshot'
      The stderr should not include 'Permission denied'
      The line 1 of output should eq 'Bedtime mode on: awake 1h (-i)'
      The line 2 of output should eq "$2"
      The path "${BEDTIME_LIGHT_LOG}" should not be exist
      The path "${LUMOS_TEST_DIRECTORY}/retry-attempted" should not be exist
    End
  End

  Describe 'when a snapshot contains invalid bytes or text'
    Parameters
      '' '1\000garbage'
      '' '1\000'
      '' '\000'
      '' '1\000\n'
      '\000' ''
      '' 'word'
    End

    It 'leaves the snapshot and devices untouched through end, transfer and start'
      printf '%s%b\n\n%b' '123 456 enabled 0.6250 0.3750 enabled 42' "$1" "$2" > "$(bedtime_snapshot_file)"
      backup="${LUMOS_TEST_DIRECTORY}/damaged-snapshot"
      cp "$(bedtime_snapshot_file)" "${backup}"
      echo 0 > "${BEDTIME_DISPLAY_LEVEL}"
      echo 0 > "${BEDTIME_KEYBOARD_LEVEL}"
      echo disabled > "${BEDTIME_AUTO_STATE}"
      use_live_caffeinate
      flock_descriptor() {
        touch "${LUMOS_TEST_DIRECTORY}/retry-attempted"
        return 1
      }
      leave_damaged_snapshot() {
        local deadline=$((LUMOS_FAKE_NOW + 300))
        on_bedtime_end expired 123 456
        start_caffeinate
        write_session_state "${LUMOS_FAKE_PID} timed ${deadline} -i"$'\n'bedtime
        on_bedtime_transfer "${LUMOS_FAKE_PID}" "${deadline}" 123 456
        on_bedtime_start "${LUMOS_FAKE_PID}" "${deadline}"
        cmp -s "${backup}" "$(bedtime_snapshot_file)"
      }

      When call leave_damaged_snapshot

      The status should be success
      The stderr should include 'Could not read the bedtime brightness snapshot'
      The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq 0
      The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq 0
      The contents of file "${BEDTIME_AUTO_STATE}" should eq disabled
      The path "${BEDTIME_LIGHT_LOG}" should not be exist
      The path "${LUMOS_TEST_DIRECTORY}/retry-attempted" should not be exist
    End
  End

  It 'rejects a keyboard ID beyond the unsigned 64-bit limit before restoring anything'
    snapshot='123 456 enabled 0.6250 0.0000 enabled 18446744073709551616'
    printf '%s\n' "${snapshot}" > "$(bedtime_snapshot_file)"
    echo 0 > "${BEDTIME_DISPLAY_LEVEL}"
    echo 0 > "${BEDTIME_KEYBOARD_LEVEL}"
    echo disabled > "${BEDTIME_AUTO_STATE}"
    echo disabled > "${BEDTIME_KEYBOARD_AUTO}"

    When call restore_bedtime_snapshot 123 456

    The status should be success
    The stderr should eq 'lumos: Could not read the bedtime brightness snapshot; brightness was left unchanged.'
    The contents of file "$(bedtime_snapshot_file)" should eq "${snapshot}"
    The contents of file "${BEDTIME_DISPLAY_LEVEL}" should eq 0
    The contents of file "${BEDTIME_KEYBOARD_LEVEL}" should eq 0
    The contents of file "${BEDTIME_AUTO_STATE}" should eq disabled
    The contents of file "${BEDTIME_KEYBOARD_AUTO}" should eq disabled
    The path "${BEDTIME_LIGHT_LOG}" should not be exist
  End

End
