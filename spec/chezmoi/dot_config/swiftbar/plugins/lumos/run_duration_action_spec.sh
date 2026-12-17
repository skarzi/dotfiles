# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/spec/chezmoi/dot_config/swiftbar/plugins/lumos/spec_helper.sh"

Describe 'Lumos SwiftBar duration actions'
  BeforeEach 'setup_swiftbar_test'
  AfterEach 'cleanup_swiftbar_test'

  It 'passes the idle guard, display flag, and one compound duration to Start'
    stub_lumos_status 'Lumos inactive' ''
    dialog_result='confirmed:2d 3h 45m'

    When run run_swiftbar_action start

    The status should be success
    The lines of output should eq 5
    The line 1 of output should eq 'default=[1h]'
    The line 2 of output should eq 'argument=[start]'
    The line 3 of output should eq 'argument=[--if-idle]'
    The line 4 of output should eq 'argument=[-d]'
    The line 5 of output should eq 'argument=[2d 3h 45m]'
    The stderr should eq ''
  End

  Describe 'adjusting a session'
    Parameters
      '+15m'
      '-15m'
      '-1h 30m'
    End

    It 'forwards signed durations as a single argument'
      stub_lumos_status 'Lumos active: 3h 1m remaining (PID 456, -i)' '3h 1m'
      dialog_result="confirmed:${1}"

      When run run_swiftbar_action adjust

      The status should be success
      The lines of output should eq 3
      The line 1 of output should eq 'default=[+15m]'
      The line 2 of output should eq 'argument=[adjust]'
      The line 3 of output should eq "argument=[${1}]"
      The stderr should eq ''
    End
  End

  Describe 'cancelling the duration dialog'
    Parameters
      start '1h'
      adjust '+15m'
    End

    It 'exits successfully without running Lumos'
      dialog_result=cancelled

      When run run_swiftbar_action "${1}"

      The status should be success
      The output should eq "default=[${2}]"
      The stderr should eq ''
    End
  End

  It 'shows the diagnostic when guarded Start rejects an existing session'
    stub_lumos_status 'Lumos inactive' ''
    dialog_result='confirmed:1h'
    lumos_error='lumos: Stop the current Lumos session before starting a new one.'

    When run run_swiftbar_action start

    The status should eq 1
    The lines of output should eq 6
    The line 1 of output should eq 'default=[1h]'
    The line 3 of output should eq 'argument=[--if-idle]'
    The line 6 of output should eq "alert=[${lumos_error}]"
    The stderr should eq ''
  End

  It 'shows the first diagnostic when Lumos rejects the duration'
    stub_lumos_status 'Lumos active: 3h 1m remaining (PID 456, -i)' '3h 1m'
    dialog_result='confirmed:'
    lumos_error='lumos: Adjustment must look like +30m.'

    When run run_swiftbar_action adjust

    The status should eq 1
    The lines of output should eq 4
    The line 1 of output should eq 'default=[+15m]'
    The line 2 of output should eq 'argument=[adjust]'
    The line 3 of output should eq 'argument=[]'
    The line 4 of output should eq "alert=[${lumos_error}]"
    The stderr should eq ''
  End

  It 'reports a dialog failure without running Lumos'
    dialog_result=''
    dialog_error='Unable to display a dialog.'

    When run run_swiftbar_action start

    The status should eq 1
    The lines of output should eq 2
    The line 1 of output should eq 'default=[1h]'
    The line 2 of output should eq "alert=[${dialog_error}]"
    The stderr should eq ''
  End
End
