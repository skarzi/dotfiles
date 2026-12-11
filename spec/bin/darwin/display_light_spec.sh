# shellcheck shell=bash

Describe 'display_light auto'
BeforeEach 'setup_display_light_test'

setup_display_light_test() {
  DISPLAY_LIGHT_TEST_DIRECTORY="${SHELLSPEC_TMPBASE}/display_light_${SHELLSPEC_SPEC_NO}_${SHELLSPEC_EXAMPLE_NO}"
  mkdir -p "${DISPLAY_LIGHT_TEST_DIRECTORY}/bin"
  cat > "${DISPLAY_LIGHT_TEST_DIRECTORY}/bin/uname" << 'FAKE'
#!/bin/sh
echo Darwin
FAKE
  cat > "${DISPLAY_LIGHT_TEST_DIRECTORY}/bin/osascript" << 'FAKE'
#!/bin/sh
while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do shift; done
shift
echo "$*"
FAKE
  chmod +x "${DISPLAY_LIGHT_TEST_DIRECTORY}/bin/uname" \
    "${DISPLAY_LIGHT_TEST_DIRECTORY}/bin/osascript"
}

run_display_light() {
  PATH="${DISPLAY_LIGHT_TEST_DIRECTORY}/bin:${PATH}" \
    "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/display_light.sh" "$@"
}

Parameters
get
enable
disable
End

It "passes auto $1 to DisplayServices"
When run run_display_light auto "$1"

The status should be success
The output should eq "auto $1"
The stderr should eq ''
End

It 'rejects a missing auto action before calling osascript'
When run run_display_light auto

The status should be failure
The output should eq ''
The stderr should include 'display_light: Automatic brightness needs get, enable, or disable.'
The stderr should include 'Usage: display_light.sh auto {get|enable|disable}'
End

It 'rejects an extra auto argument before calling osascript'
When run run_display_light auto get extra

The status should be failure
The output should eq ''
The stderr should include 'Usage: display_light.sh auto {get|enable|disable}'
End

It 'includes automatic brightness in generic usage'
When run run_display_light nope

The status should be failure
The output should eq ''
The stderr should include 'auto {get|enable|disable}'
End
End
