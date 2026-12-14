# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"

Describe 'run_session_hook'
  It 'passes event arguments to a matching function'
    on_watch_end() { echo "$*"; }

    When call run_session_hook watch end stopped 123

    The status should be success
    The output should eq 'stopped 123'
  End

  It 'succeeds silently when the hook is undefined'
    When call run_session_hook watch transfer 123

    The status should be success
    The output should be blank
  End
End
