# shellcheck shell=bash

Describe 'keyboard_light bedtime'
  BeforeEach 'setup_keyboard_light_test'
  AfterEach 'teardown_keyboard_light_test'

  setup_keyboard_light_test() {
    KEYBOARD_TEST_DIRECTORY="$(mktemp -d "${SHELLSPEC_TMPBASE}/keyboard-light.XXXXXX")"
    local test_home="${KEYBOARD_TEST_DIRECTORY}/home"
    mkdir -p "${KEYBOARD_TEST_DIRECTORY}/bin" "${test_home}/.local/bin" "${test_home}/.cache"
    cat > "${KEYBOARD_TEST_DIRECTORY}/bin/uname" << 'FAKE'
#!/bin/sh
echo Darwin
FAKE
    cat > "${KEYBOARD_TEST_DIRECTORY}/bin/clang" << 'FAKE'
#!/bin/sh
exit 99
FAKE
    cat > "${test_home}/.local/bin/keyboard_light" << 'FAKE'
#!/bin/sh
level_file="${HOME}/keyboard-level"
case "$*" in
  'bedtime get 42') printf '%s enabled 42\n' "$(cat "${level_file}")" ;;
  'bedtime set 42 0') echo 0 > "${level_file}" ;;
  get) cat "${level_file}" ;;
  set\ *) printf '%s\n' "$2" > "${level_file}" ;;
  *) exit 1 ;;
esac
FAKE
    chmod +x "${KEYBOARD_TEST_DIRECTORY}/bin/uname" "${KEYBOARD_TEST_DIRECTORY}/bin/clang" \
      "${test_home}/.local/bin/keyboard_light"
    echo 0.3750 > "${test_home}/keyboard-level"
    echo 0.1250 > "${test_home}/.cache/keyboard-light-brightness"
  }

  teardown_keyboard_light_test() {
    rm -rf "${KEYBOARD_TEST_DIRECTORY}"
  }

  It 'lets a manual toggle restore the level that bedtime dimmed'
    dim_and_toggle_keyboard() {
      local script="${SHELLSPEC_PROJECT_ROOT}/bin/darwin/keyboard_light.sh"
      local -x HOME="${KEYBOARD_TEST_DIRECTORY}/home" PATH="${KEYBOARD_TEST_DIRECTORY}/bin:${PATH}"
      "${script}" bedtime set 42 0 && "${script}" toggle && "${script}" get
    }

    When run dim_and_toggle_keyboard

    The status should be success
    The output should eq '0.3750'
    The contents of file "${KEYBOARD_TEST_DIRECTORY}/home/.cache/keyboard-light-brightness" should eq '0.3750'
  End
End
