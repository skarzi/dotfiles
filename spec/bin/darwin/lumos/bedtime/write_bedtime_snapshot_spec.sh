# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/bedtime/spec_helper.sh"

Describe 'write_bedtime_snapshot'
  BeforeEach 'setup_bedtime_start_test'
  AfterEach 'teardown_bedtime_start_test'
  Describe 'publishing marker ownership from different umasks'
    Parameters
      000
      777
    End

    It 'writes mode 0600 and preserves the caller umask'
      claim_and_report_mode() (
        umask "$1"
        write_bedtime_snapshot 123 456 enabled 0.6250 0.3750 enabled 42 || return 1
        ls -l "$(bedtime_snapshot_file)" | cut -c1-10
        umask
      )

      When call claim_and_report_mode "$1"

      The status should be success
      The line 1 of output should eq '-rw-------'
      The line 2 of output should eq "0$1"
      The contents of file "$(bedtime_snapshot_file)" should eq '123 456 enabled 0.6250 0.3750 enabled 42'
    End
  End

End
