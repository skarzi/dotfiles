#!/usr/bin/env bash
# shellcheck shell=bash

set -eufo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "display_light: This script supports macOS only." >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR

# shellcheck disable=SC2034  # Used by `lib/light_common.sh`.
{
  readonly LIGHT_NAME="display_light"
  readonly BRIGHTNESS_CACHE_FILE="${HOME}/.cache/display-light-brightness"
  readonly OFF_THRESHOLD="0.01"
  readonly DEFAULT_BRIGHTNESS="0.6"
  # Required, so a bare call cannot black out the screen.
  readonly DEFAULT_COMMAND=""
}

# JXA bridge to the private `DisplayServices.framework`, run via `osascript`.
# Arguments (after `--`): `get`, `set <0.0-1.0>`, or
# `auto <get|enable|disable>`.
JXA="$(
  cat << 'EOF'
ObjC.import('stdlib');
ObjC.import('AppKit');

function fail(message) {
  console.log('display_light: ' + message);
  $.exit(1);
}

function run(argv) {
  const level = parseFloat(argv[1]);
  const isLevel = /^(\d+|\d*\.\d+)$/.test(argv[1] || '') && level <= 1;
  const isAutoCommand = argv[0] === 'auto' &&
    ['get', 'enable', 'disable'].includes(argv[1]);
  if (argv[0] !== 'get' && !(argv[0] === 'set' && isLevel) &&
      !isAutoCommand) {
    fail('Expected "get", "set <0.0-1.0>", or "auto <get|enable|disable>".');
  }
  const bundle = $.NSBundle.bundleWithPath(
    '/System/Library/PrivateFrameworks/DisplayServices.framework');
  if (!bundle.load) {
    fail('Failed to load DisplayServices.framework.');
  }
  ObjC.bindFunction('DisplayServicesGetBrightness',
    ['int', ['unsigned int', 'float *']]);
  ObjC.bindFunction('DisplayServicesSetBrightness',
    ['int', ['unsigned int', 'float']]);
  ObjC.bindFunction('DisplayServicesCanChangeBrightness',
    ['bool', ['unsigned int']]);
  ObjC.bindFunction('CGDisplayIsBuiltin', ['bool', ['unsigned int']]);

  const display = ObjC.unwrap($.NSScreen.screens)
    .map((s) => ObjC.unwrap(s.deviceDescription.objectForKey('NSScreenNumber')))
    .find((id) => $.CGDisplayIsBuiltin(id));
  if (display === undefined || !$.DisplayServicesCanChangeBrightness(display)) {
    fail('No adjustable built-in display was found.');
  }

  if (argv[0] === 'auto') {
    ObjC.bindFunction('DisplayServicesHasAmbientLightCompensation',
      ['bool', ['unsigned int']]);
    ObjC.bindFunction('DisplayServicesAmbientLightCompensationEnabled',
      ['int', ['unsigned int', 'bool *']]);
    ObjC.bindFunction('DisplayServicesEnableAmbientLightCompensation',
      ['int', ['unsigned int', 'bool']]);
    if (!$.DisplayServicesHasAmbientLightCompensation(display)) {
      fail('The built-in display does not support automatic brightness.');
    }
    const autoBrightnessStatus = Ref();
    if ($.DisplayServicesAmbientLightCompensationEnabled(
        display, autoBrightnessStatus) !== 0) {
      fail('Failed to read automatic brightness.');
    }
    if (argv[1] === 'get') {
      return autoBrightnessStatus[0] ? 'enabled' : 'disabled';
    }
    const shouldEnableAutomaticBrightness = argv[1] === 'enable';
    if (Boolean(autoBrightnessStatus[0]) === shouldEnableAutomaticBrightness) {
      return undefined;
    }
    if ($.DisplayServicesEnableAmbientLightCompensation(
        display, shouldEnableAutomaticBrightness) !== 0) {
      fail('Failed to change automatic brightness.');
    }
    if ($.DisplayServicesAmbientLightCompensationEnabled(
        display, autoBrightnessStatus) !== 0 ||
        Boolean(autoBrightnessStatus[0]) !== shouldEnableAutomaticBrightness) {
      fail('Automatic brightness did not change.');
    }
    return undefined;
  }

  if (argv[0] === 'get') {
    const ref = Ref();
    if ($.DisplayServicesGetBrightness(display, ref) !== 0) {
      fail('Failed to read the display brightness.');
    }
    return ref[0].toFixed(4);
  }
  if ($.DisplayServicesSetBrightness(display, level) !== 0) {
    fail('DisplayServices refused the brightness change.');
  }
  return undefined;
}
EOF
)"
readonly JXA

# Print the current built-in display brightness.
# Outputs:
#   brightness (0.0000-1.0000) to STDOUT
get_brightness() {
  osascript -l JavaScript -e "${JXA}" -- get
}

# Set the built-in display brightness, without validation or caching.
# Arguments:
#   ${1}: brightness (0.0-1.0)
apply_brightness() {
  osascript -l JavaScript -e "${JXA}" -- set "${1}"
}

# shellcheck source=/dev/null  # Lib sits next to the script.
source "${SCRIPT_DIR}/lib/light_common.sh"

# Read or change automatic brightness for the built-in display.
# Arguments:
#   ${1}: `get`, `enable`, or `disable`
# Outputs:
#   `enabled` or `disabled` for `get`; errors and usage to STDERR
# Returns:
#   `1` for an invalid action or a rejected/unverified system change
auto_brightness() {
  local automatic_brightness_action="${1:-}"
  case "${automatic_brightness_action}" in
    get | enable | disable)
      osascript -l JavaScript -e "${JXA}" -- auto \
        "${automatic_brightness_action}"
      ;;
    *)
      echo "display_light: Automatic brightness needs get, enable, or disable." >&2
      echo "Usage: display_light.sh auto {get|enable|disable}" >&2
      return 1
      ;;
  esac
}

# Dispatch display-specific commands before the shared brightness commands.
display_main() {
  case "${1:-}" in
    toggle | get | set) main "$@" ;;
    auto)
      if [[ $# -ne 2 ]]; then
        auto_brightness ""
        return 1
      fi
      auto_brightness "${2}"
      ;;
    *)
      echo "display_light: Unknown or missing command." >&2
      echo "Usage: display_light.sh [toggle|get|set <0.0-1.0>|auto {get|enable|disable}]" >&2
      return 1
      ;;
  esac
}

display_main "$@"
