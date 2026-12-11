# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/chezmoi/dot_bash_completion.d/completions/display_light.bash"

show_completions() {
  "$@"
  if ((${#COMPREPLY[@]} > 0)); then
    printf '%s\n' "${COMPREPLY[@]}"
  fi
}

Describe 'display_light completion'
  It 'offers automatic brightness control'
    COMP_WORDS=(display_light "")
    COMP_CWORD=1

    When call show_completions _complete_display_light

    The output should include 'auto'
  End

  It 'offers automatic brightness actions'
    COMP_WORDS=(display_light auto "")
    COMP_CWORD=2

    When call show_completions _complete_display_light

    The line 1 of output should eq 'get'
    The line 2 of output should eq 'enable'
    The line 3 of output should eq 'disable'
  End
End
