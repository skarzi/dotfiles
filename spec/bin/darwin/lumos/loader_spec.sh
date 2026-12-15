# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"

Describe 'lumos loader'
  BeforeEach 'setup_test_environment'
  AfterEach 'teardown_test_environment'

  run_lumos_help() (
    cd -- "${LUMOS_TEST_DIRECTORY}" || return 1
    "${1}" help
  )

  It 'runs from an unrelated working directory'
    When run run_lumos_help "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"

    The status should be success
    The line 1 of output should start with 'Usage: lumos'
  End

  It 'fails before dispatch when a private module is missing'
    script="${LUMOS_TEST_DIRECTORY}/lumos.sh"
    modules="${LUMOS_TEST_DIRECTORY}/lib/lumos"
    mkdir -p "${modules}"
    cp -p "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh" "${script}"
    cp "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lib/lumos/"{session.sh,cli.sh} "${modules}"

    When run run_lumos_help "${script}"

    The status should eq 1
    The stderr should eq "lumos: Cannot load module ${modules}/bedtime.sh."
    The output should be blank
  End
End
