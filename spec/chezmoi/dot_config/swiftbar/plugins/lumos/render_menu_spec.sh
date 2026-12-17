# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/spec/chezmoi/dot_config/swiftbar/plugins/lumos/spec_helper.sh"

Describe 'Lumos SwiftBar menu'
  BeforeEach 'setup_swiftbar_test'
  AfterEach 'cleanup_swiftbar_test'

  It 'offers Start and Bedtime when Lumos is idle'
    stub_lumos_status 'Lumos inactive' ''

    When run run_swiftbar_plugin

    The status should be success
    The lines of output should eq 5
    The line 1 of output should eq "${title_options}"
    The line 2 of output should eq '---'
    The line 3 of output should eq 'Lumos inactive'
    The line 4 of output should eq "Start with display awake… | ${prompt_action} param1=start ${action_options}"
    The line 5 of output should eq "Bedtime (12h) | ${action} param1=bedtime ${action_options}"
    The stderr should eq ''
  End

  Describe 'timed sessions'
    Parameters
      '1h 4m (23:00)' '1h 4m' '1h 4m (23:00)'
      '4h 2m (17.12 01:00)' '4h 2m' '4h 2m (17.12 01:00)'
      '<1m' '<1m' '0m 7s'
    End

    It 'shows the countdown in the bar and offers details and actions in the menu'
      details="Lumos active: ${3} remaining (PID 456, -i -d)"
      stub_lumos_status "${details}" "${1}"

      When run run_swiftbar_plugin

      The status should be success
      The lines of output should eq 6
      The line 1 of output should eq " ${2}${active_title_options}"
      The line 2 of output should eq '---'
      The line 3 of output should eq "${3} remaining (PID 456, -i -d)"
      The line 4 of output should eq "Stop | ${action} param1=stop ${action_options}"
      The line 5 of output should eq "Adjust time… | ${prompt_action} param1=adjust ${action_options}"
      The line 6 of output should eq "Bedtime (12h) | ${action} param1=bedtime ${action_options}"
    End
  End

  Describe 'watched processes and foreground commands'
    Parameters
      'w-123' 'watching PID 123'
      'r-123' 'running a command'
    End

    It 'shows only the icon in the bar and offers details, Stop, and Bedtime in the menu'
      details="Lumos active: ${2} (PID 456, -i)"
      stub_lumos_status "${details}" "${1}"

      When run run_swiftbar_plugin

      The status should be success
      The lines of output should eq 5
      The line 1 of output should eq "${active_title_options}"
      The line 2 of output should eq '---'
      The line 3 of output should eq "${2} (PID 456, -i)"
      The line 4 of output should eq "Stop | ${action} param1=stop ${action_options}"
      The line 5 of output should eq "Bedtime (12h) | ${action} param1=bedtime ${action_options}"
    End
  End

  It 'shows the recovery message and Stop when expired caffeinate is still running'
    details='Lumos expired, but caffeinate is still running. Run `lumos stop`.'
    stub_lumos_status "${details}" ''

    When run run_swiftbar_plugin

    The status should be success
    The lines of output should eq 5
    The line 1 of output should eq "${active_title_options}"
    The line 2 of output should eq '---'
    The line 3 of output should eq "${details}"
    The line 4 of output should eq "Stop | ${action} param1=stop ${action_options}"
    The line 5 of output should eq "Bedtime (12h) | ${action} param1=bedtime ${action_options}"
  End

  It 'shows idle details, Start, and Bedtime when a timed session ends between reads'
    stub_lumos_status 'Lumos active: 0m 7s remaining (PID 456, -i)' '' 'Lumos inactive'

    When run run_swiftbar_plugin

    The status should be success
    The lines of output should eq 5
    The line 1 of output should eq "${title_options}"
    The line 2 of output should eq '---'
    The line 3 of output should eq 'Lumos inactive'
    The line 4 of output should eq "Start with display awake… | ${prompt_action} param1=start ${action_options}"
    The line 5 of output should eq "Bedtime (12h) | ${action} param1=bedtime ${action_options}"
  End

  Describe 'when a timed session changes kind between reads'
    Parameters
      'w-123' 'watching PID 123'
      'r-123' 'running a command'
    End

    It 'shows the new session details and offers Stop and Bedtime'
      details="Lumos active: ${2} (PID 789, -i)"
      stub_lumos_status 'Lumos active: 0m 7s remaining (PID 456, -i)' "${1}" "${details}"

      When run run_swiftbar_plugin

      The status should be success
      The lines of output should eq 5
      The line 1 of output should eq "${active_title_options}"
      The line 2 of output should eq '---'
      The line 3 of output should eq "${2} (PID 789, -i)"
      The line 4 of output should eq "Stop | ${action} param1=stop ${action_options}"
      The line 5 of output should eq "Bedtime (12h) | ${action} param1=bedtime ${action_options}"
    End
  End

  It 'prints nothing when short status fails'
    cat > "${lumos}" <<'EOF'
if [[ "${*}" == status ]]; then
  echo 'Lumos active: 12m 4s remaining (PID 456, -i)'
  exit 0
fi
echo 12m
echo "Lumos status failed" >&2
exit 1
EOF

    When run run_swiftbar_plugin

    The status should be success
    The output should eq ''
    The stderr should eq ''
  End

  It 'prints nothing when full status fails'
    printf '%s\n' 'echo "Lumos status failed" >&2' 'exit 1' > "${lumos}"

    When run run_swiftbar_plugin

    The status should be success
    The output should eq ''
    The stderr should eq ''
  End
End
