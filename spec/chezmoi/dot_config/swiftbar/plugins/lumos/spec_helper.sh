# shellcheck shell=bash

setup_swiftbar_test() {
  test_dir="$(mktemp -d "${SHELLSPEC_TMPBASE}/lumos-swiftbar.XXXXXXXX")"
  test_home="${test_dir}/home with spaces"
  lumos="${test_home}/dotfiles/bin/darwin/lumos.sh"
  plugin="${test_home}/lumos.30s.sh"
  mkdir -p "${lumos%/*}"
  cp "${SHELLSPEC_PROJECT_ROOT}/chezmoi/dot_config/swiftbar/plugins/executable_lumos.30s.sh" "${plugin}"
  action="bash=\"/opt/homebrew/bin/bash\" param0=\"${lumos}\""
  prompt_action="bash=\"/opt/homebrew/bin/bash\" param0=\"${plugin}\""
  action_options="terminal=false refresh=true"
  title_options=' | dropdown=false font=HackNF-Regular'
  active_title_options="${title_options} color=#3A382F,#FFFCE8"
  action_log="${test_dir}/actions"
  : > "${action_log}"
}

cleanup_swiftbar_test() {
  rm -rf "${test_dir}"
}

run_swiftbar_plugin() (
  export HOME="${test_home}"
  export action_log lumos_error
  # Let the specs run without Homebrew's Bash path on Linux.
  function /opt/homebrew/bin/bash() {
    command "${BASH}" "${@}"
  }
  osascript() {
    if [[ "${1}" == -e && "${2}" == *'display alert'* && "${3}" == -- && "${#}" -eq 4 ]]; then
      printf 'alert=[%s]\n' "${4}" >> "${action_log}"
    elif [[ "${1}" == -e && "${2}" == *'display dialog'* && "${3}" == -- && "${#}" -eq 5 && -v dialog_result ]]; then
      printf 'default=[%s]\n' "${5}" >> "${action_log}"
      if [[ -v dialog_error ]]; then
        printf '%s\n' "${dialog_error}" >&2
        return 1
      fi
      printf '%s\n' "${dialog_result}"
    else
      printf 'Unexpected osascript invocation\n' >&2
      return 2
    fi
  }
  source "${plugin}" "${@}"
)

run_swiftbar_action() {
  local status=0
  run_swiftbar_plugin "${@}" || status="${?}"
  cat "${action_log}"
  return "${status}"
}

stub_lumos_status() {
  printf '%s\n' "${1}" > "${lumos}.status"
  {
    printf 'short_status=%q\nnext_status=%q\n' "${2}" "${3-${1}}"
    cat <<'EOF'
case "${*}" in
  status) cat "${0}.status" ;;
  'status --short')
    printf '%s\n' "${next_status}" > "${0}.status"
    printf '%s\n' "${short_status}"
    ;;
  start\ * | adjust\ *)
    printf 'argument=[%s]\n' "${@}" >> "${action_log}"
    if [[ -n "${lumos_error:-}" ]]; then
      printf '%s\n' "${lumos_error}" 'Usage: lumos ...' >&2
      exit 1
    fi
    ;;
  *) exit 2 ;;
esac
EOF
  } > "${lumos}"
}
