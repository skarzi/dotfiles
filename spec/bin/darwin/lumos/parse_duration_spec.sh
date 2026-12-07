# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"

Describe 'parse_duration'
  BeforeEach 'setup_test_environment'
  AfterEach 'teardown_test_environment'

  Describe 'valid durations'
    Parameters
      "30s" "30"
      "15m" "900"
      "90m" "5400"
      "2h" "7200"
      "12h" "43200"
      "1d" "86400"
      "5d" "432000"
      "999999s" "999999"
      "1h30m" "5400"
      "2d 3h 45m" "186300"
      "1d2h 3m4s" "93784"
    End

    It "converts $1 to $2 seconds"
      When call parse_duration "$1"

      The status should be success
      The output should eq "$2"
    End
  End

  Describe 'invalid durations'
    Parameters
      "0m"
      "0d"
      "-5m"
      "1.5h"
      "30m1h"
      "1h 2h"
      "1h 0m"
      "1h garbage"
      "1h "
      " 1h"
      "5w"
      "05m"
      ""
      "m"
      "1000000s"
    End

    It "rejects '$1'"
      When call parse_duration "$1"

      The status should be failure
      The output should eq ""
    End
  End
End
