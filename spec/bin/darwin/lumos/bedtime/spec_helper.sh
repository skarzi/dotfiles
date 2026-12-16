# shellcheck shell=bash
# Brightness fakes and lifecycle shared by bedtime-specific specs.

setup_bedtime_start_test() {
  setup_test_environment
  export BEDTIME_AUTO_STATE="${LUMOS_TEST_DIRECTORY}/auto-state"
  export BEDTIME_DISPLAY_LEVEL="${LUMOS_TEST_DIRECTORY}/display-level"
  export BEDTIME_KEYBOARD_LEVEL="${LUMOS_TEST_DIRECTORY}/keyboard-level"
  export BEDTIME_KEYBOARD_AUTO="${LUMOS_TEST_DIRECTORY}/keyboard-auto"
  export BEDTIME_LIGHT_LOG="${LUMOS_TEST_DIRECTORY}/light.log"
  mkdir -p "${HOME}/dotfiles/bin/darwin" "$(dirname "$(state_file)")"
  echo enabled > "${BEDTIME_AUTO_STATE}"
  echo 0.6250 > "${BEDTIME_DISPLAY_LEVEL}"
  echo 0.3750 > "${BEDTIME_KEYBOARD_LEVEL}"
  echo enabled > "${BEDTIME_KEYBOARD_AUTO}"
  cat > "${HOME}/dotfiles/bin/darwin/display_light.sh" << 'FAKE'
#!/bin/sh
echo "display:$*" >> "${BEDTIME_LIGHT_LOG}"
case "$*" in
'auto get')
  if [ "${BEDTIME_FAIL_AUTO_GET:-false}" = true ]; then exit 1; fi
  cat "${BEDTIME_AUTO_STATE}"
  ;;
'auto disable')
  if [ "${BEDTIME_REJECT_AUTO_DISABLE:-false}" = true ]; then exit 1; fi
  echo disabled > "${BEDTIME_AUTO_STATE}"
  if [ "${BEDTIME_FAIL_AUTO_DISABLE:-false}" = true ]; then exit 1; fi
  ;;
'auto enable')
  if [ "${BEDTIME_FAIL_AUTO_ENABLE:-false}" = true ]; then exit 1; fi
  if [ -f "${BEDTIME_FAIL_AUTO_ENABLE_FILE:-}" ]; then exit 1; fi
  echo enabled > "${BEDTIME_AUTO_STATE}"
  ;;
get)
  if [ "${BEDTIME_FAIL_DISPLAY_GET:-false}" = true ] || [ -f "${BEDTIME_FAIL_DISPLAY_GET_FILE:-}" ]; then exit 1; fi
  cat "${BEDTIME_DISPLAY_LEVEL}"
  ;;
set\ *)
  if [ "${BEDTIME_FAIL_DISPLAY:-false}" = true ] || [ -f "${BEDTIME_FAIL_DISPLAY_SET_FILE:-}" ]; then exit 1; fi
  echo "$2" > "${BEDTIME_DISPLAY_LEVEL}"
  ;;
esac
FAKE
  cat > "${HOME}/dotfiles/bin/darwin/keyboard_light.sh" << 'FAKE'
#!/bin/sh
echo "keyboard:$*" >> "${BEDTIME_LIGHT_LOG}"
if [ "$1" != bedtime ]; then exit 1; fi
keyboard_id="${BEDTIME_KEYBOARD_ID:-42}"
if [ "${3:-${keyboard_id}}" != "${keyboard_id}" ]; then exit 1; fi
case "$2" in
get)
  if [ "${BEDTIME_FAIL_KEYBOARD_GET:-false}" = true ]; then exit 1; fi
  if [ -f "${BEDTIME_FAIL_KEYBOARD_GET_FILE:-}" ]; then exit 1; fi
  if [ "${BEDTIME_FAIL_KEYBOARD_AUTO_GET:-false}" = true ]; then
    echo 'keyboard_light: keyboard automatic brightness cannot be restored' >&2
    exit 1
  fi
  printf '%s %s %s\n' "$(cat "${BEDTIME_KEYBOARD_LEVEL}")" "$(cat "${BEDTIME_KEYBOARD_AUTO}")" "${keyboard_id}"
  ;;
set)
  if [ "$4" = 0 ] && [ -f "${BEDTIME_HOLD_KEYBOARD_SET_FILE:-}" ]; then
    touch "${BEDTIME_HOLD_KEYBOARD_SET_FILE}.ready"
    while [ -f "${BEDTIME_HOLD_KEYBOARD_SET_FILE}" ]; do /bin/sleep 0.02; done
  fi
  echo disabled > "${BEDTIME_KEYBOARD_AUTO}"
  if [ "${BEDTIME_FAIL_KEYBOARD:-false}" = true ]; then
    echo 'keyboard_light: CoreBrightness refused the change' >&2
    exit 1
  fi
  echo "$4" > "${BEDTIME_KEYBOARD_LEVEL}"
  ;;
auto)
  if [ "${BEDTIME_FAIL_KEYBOARD_AUTO_RESTORE:-false}" = true ]; then exit 1; fi
  echo "$4" > "${BEDTIME_KEYBOARD_AUTO}"
  ;;
esac
FAKE
  chmod +x "${HOME}/dotfiles/bin/darwin/display_light.sh" \
    "${HOME}/dotfiles/bin/darwin/keyboard_light.sh"
  write_session_state "123 timed $((LUMOS_FAKE_NOW + 3600)) -i"

  # `setup_test_environment` replaces this function to protect real devices.
  source "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
}

teardown_bedtime_start_test() {
  local snapshot
  snapshot="$(bedtime_snapshot_file)"
  if [[ -f "${snapshot}" && ! -L "${snapshot}" && ! -r "${snapshot}" ]]; then chmod 600 "${snapshot}"; fi
  unset BEDTIME_FAIL_AUTO_GET BEDTIME_FAIL_AUTO_DISABLE \
    BEDTIME_FAIL_AUTO_ENABLE BEDTIME_FAIL_AUTO_ENABLE_FILE BEDTIME_FAIL_DISPLAY BEDTIME_FAIL_KEYBOARD \
    BEDTIME_REJECT_AUTO_DISABLE BEDTIME_FAIL_DISPLAY_GET BEDTIME_FAIL_KEYBOARD_GET \
    BEDTIME_FAIL_DISPLAY_GET_FILE BEDTIME_FAIL_DISPLAY_SET_FILE BEDTIME_FAIL_KEYBOARD_GET_FILE \
    BEDTIME_HOLD_KEYBOARD_SET_FILE \
    BEDTIME_FAIL_KEYBOARD_AUTO_GET BEDTIME_FAIL_KEYBOARD_AUTO_RESTORE BEDTIME_KEYBOARD_ID
  teardown_test_environment
}

bedtime_and_report() {
  local status=0
  on_bedtime_start "${1:-123}" $((LUMOS_FAKE_NOW + 3600)) || status=$?
  cat "${BEDTIME_LIGHT_LOG}" 2> /dev/null || true
  if [[ -f "$(bedtime_snapshot_file)" ]]; then
    echo "owner=$(cat "$(bedtime_snapshot_file)")"
  else
    echo 'owner=absent'
  fi
  return "${status}"
}

# Waits for a background fake to reach a test gate.
wait_for_bedtime_test_file() {
  local attempt
  for attempt in {1..250}; do
    if [[ -f "${1}" ]]; then return 0; fi
    /bin/sleep 0.02
  done
  return 1
}
