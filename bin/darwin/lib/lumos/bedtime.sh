# shellcheck shell=bash
# shellcheck disable=SC2154  # Session globals are assigned by read_session in session.sh.

# Manages bedtime brightness ownership, restoration, and retries.

# Prints the bedtime brightness snapshot path to stdout.
bedtime_snapshot_file() {
  printf '%s.bedtime\n' "$(state_file)" || return 1
  return 0
}

# Checks whether `${1}` is a light level in [0, 1], keeping nonzero levels
# distinct from off. Returns 1 for an invalid level.
is_valid_bedtime_level() {
  [[ "${1}" =~ ^(0|0?\.[0-9]+|1(\.0+)?)$ ]] || return 1
  return 0
}

# Prints the validated brightness of `${1}`. For a keyboard, `${2}` is its ID.
# Uses HOME to locate the tool. Returns 1 if the reading is unavailable.
read_bedtime_level() {
  local light="${HOME}/dotfiles/bin/darwin/${1}_light.sh" level
  if [[ "${1}" == keyboard ]]; then
    level="$("${light}" bedtime get "${2}" 2> /dev/null)" || return 1
    level="${level%% *}"
  else
    level="$("${light}" get)" || return 1
  fi
  is_valid_bedtime_level "${level}" || return 1
  printf '%s\n' "${level}" || return 1
  return 0
}

# Validates a keyboard level, automatic mode, and ID, or three absent values.
is_valid_bedtime_keyboard() {
  local LC_ALL=C max_keyboard_id=18446744073709551615
  if [[ "${1} ${2} ${3}" == '- - -' ]]; then return 0; fi
  is_valid_bedtime_level "${1}" && [[ "${2}" =~ ^(enabled|disabled)$ && "${3}" =~ ^(0|[1-9][0-9]{0,19})$ ]] || return 1
  # shellcheck disable=SC2071  # Use lexical order to avoid signed overflow.
  if [[ "${#3}" -eq 20 && "${3}" > "${max_keyboard_id}" ]]; then return 1; fi
  return 0
}

# Loads the snapshot fields and checkpoint status into globals.
# Pass `quiet` as `${1}` to suppress the diagnostic on stderr.
# Returns 1 for an absent snapshot and 2 for an unreadable or damaged one.
read_bedtime_snapshot() {
  local file
  if file="$(bedtime_snapshot_file)"; then
    [[ -e "${file}" || -L "${file}" ]] || return 1
    if [[ ! -L "${file}" && -f "${file}" && -r "${file}" ]] \
      && read_bedtime_snapshot_fields "${file}"; then
      return 0
    fi
  fi
  if [[ "${1:-}" != quiet ]]; then
    print_error "Could not read the bedtime brightness snapshot; brightness was left unchanged."
  fi
  return 2
}

# Parses snapshot file `${1}` and publishes its fields after a complete read.
# Globals:
#   bedtime_pid, bedtime_deadline, bedtime_auto, bedtime_display,
#   bedtime_keyboard, bedtime_keyboard_auto, bedtime_keyboard_id,
#   bedtime_completed and has_torn_bedtime_checkpoint (set).
# Returns:
#   1 if the snapshot cannot be read or contains invalid data.
read_bedtime_snapshot_fields() {
  local pid deadline auto display keyboard keyboard_auto keyboard_id extra checkpoint
  local display_pending="" keyboard_pending="" last_checkpoint="" completed=""
  local has_torn_checkpoint=false number='[1-9][0-9]{0,11}'
  local snapshot end_marker=$'\001' has_reached_end=false
  # With the session lock held during mutations, capture one complete read.
  # The final marker preserves the difference between EOF and a newline.
  snapshot="$(/usr/bin/perl -e '
    my $snapshot = "";
    my $length;
    while ($length = sysread(STDIN, my $chunk, 8192)) {
      exit 1 if $chunk =~ /[\x00\x01]/;
      $snapshot .= $chunk;
    }
    exit 1 unless defined $length;
    print $snapshot, chr(1);
  ' 2> /dev/null < "${1}")" || return 1
  {
    read -r pid deadline auto display keyboard keyboard_auto keyboard_id extra || return 1
    [[ "${pid}" =~ ^${number}$ && -z "${extra}" ]] || return 1
    [[ "${deadline}" =~ ^${number}$ && "${auto}" =~ ^(enabled|disabled|-)$ ]] || return 1
    [[ "${display}" == - ]] || is_valid_bedtime_level "${display}" || return 1
    is_valid_bedtime_keyboard "${keyboard}" "${keyboard_auto}" "${keyboard_id}" || return 1
    if [[ "${display}" != - ]]; then display_pending+="1"; fi
    if [[ "${auto}" == enabled ]]; then display_pending+="4"; fi
    if [[ "${keyboard}" != - ]]; then keyboard_pending="23"; fi
    while IFS= read -r checkpoint; do
      if [[ "${checkpoint}" == *"${end_marker}" ]]; then
        checkpoint="${checkpoint%"${end_marker}"}"
        has_reached_end=true
        if [[ -z "${checkpoint}" ]]; then break; fi
        has_torn_checkpoint=true
      fi
      [[ -n "${checkpoint}" ]] || continue
      [[ "${checkpoint}" != "${last_checkpoint}" ]] || continue
      case "${checkpoint}" in
        1 | 4)
          [[ "${checkpoint}" == "${display_pending:0:1}" ]] || return 1
          display_pending="${display_pending:1}"
          ;;
        2 | 3)
          [[ "${checkpoint}" == "${keyboard_pending:0:1}" ]] || return 1
          keyboard_pending="${keyboard_pending:1}"
          ;;
        *) return 1 ;;
      esac
      last_checkpoint="${checkpoint}"
      completed+="${completed:+$'\n'}${checkpoint}"
    done
  } 2> /dev/null <<< "${snapshot}" || return 1
  [[ "${has_reached_end}" == true ]] || return 1
  bedtime_pid="${pid}" bedtime_deadline="${deadline}" bedtime_auto="${auto}"
  bedtime_display="${display}" bedtime_keyboard="${keyboard}"
  bedtime_keyboard_auto="${keyboard_auto}" bedtime_keyboard_id="${keyboard_id}"
  bedtime_completed="${completed}" has_torn_bedtime_checkpoint="${has_torn_checkpoint}"
  return "${?}"
}

# Checks whether PID `${1}` and deadline `${2}` own the loaded snapshot.
# Reads `bedtime_pid` and `bedtime_deadline`. Returns 1 on mismatch.
is_bedtime_snapshot_owned_by() {
  [[ -n "${1}" && "${bedtime_pid} ${bedtime_deadline}" == "${1} ${2}" ]] || return 1
  return 0
}

# Retries bedtime cleanup when the snapshot has no live owner.
# Arguments:
#   ${1}: End reason passed to the bedtime end hook.
#   ${2}: Retired command.
#   ${3}: Retired assertion PID.
#   ${4}: Retired session value.
#   ${5}: Optional deadline cutoff for orphan recovery.
# Reads the loaded owner and deadline, and checks for a live bedtime session.
recover_orphaned_bedtime() {
  read_bedtime_snapshot || return 0
  if [[ -n "${5:-}" && "${bedtime_deadline}" -gt "${5}" ]]; then return 0; fi
  if [[ "${2}" != bedtime ]] || ! is_bedtime_snapshot_owned_by "${3}" "${4}"; then
    if (read_session && [[ "${session_command}" == bedtime ]]); then return 0; fi
    on_bedtime_end "${1}" "${bedtime_pid}" "${bedtime_deadline}" || true
  fi
  return 0
}

# Publishes a private snapshot before any changes. Transfer preserves the
# saved readings and can carry over the completed checkpoints.
# Arguments:
#   ${1}: Owner PID.
#   ${2}: Owner deadline.
#   ${3}: Display automatic brightness mode or `-`.
#   ${4}: Display brightness or `-`.
#   ${5}: Keyboard brightness or `-`.
#   ${6}: Keyboard automatic brightness mode or `-`.
#   ${7}: Keyboard ID or `-`.
#   ${8}: Optional newline-separated checkpoints.
# Returns the publication status from `write_private_state`.
write_bedtime_snapshot() {
  write_private_state "$(bedtime_snapshot_file)" "${1} ${2} ${3} ${4} ${5} ${6} ${7}" ${8:+"${8}"}
  return "${?}"
}

# Restores device `${1}` to saved level `${2}` if it is still off. For a
# keyboard, `${3}` is its ID.
# Uses HOME to locate the light tool. Reports a read or write failure to
# stderr and returns 1.
restore_bedtime_level() {
  local current zero='^(0|0?\.0+)$'
  local -a set_arguments=(set "${2}")
  if [[ "${1}" == keyboard ]]; then set_arguments=(bedtime set "${3}" "${2}"); fi
  if [[ "${2}" =~ ${zero} ]]; then return 0; fi
  if ! current="$(read_bedtime_level "${1}" "${3:-}")"; then
    print_error "Could not read the ${1} brightness for restoration."
    return 1
  fi
  if [[ "${current}" =~ ${zero} ]] \
    && ! "${HOME}/dotfiles/bin/darwin/${1}_light.sh" "${set_arguments[@]}"; then
    print_error "Could not restore the ${1} brightness."
    return 1
  fi
  return 0
}

# Appends checkpoint `${1}` to descriptor 202 under the session lock.
# Appending preserves the inode and the retry worker's lock.
# Reports write failure to stderr and returns 1.
record_bedtime_restoration() {
  if ! printf '\n%s\n' "${1}" >&202; then
    print_error "Could not record bedtime brightness restoration."
    return 1
  fi
  return 0
}

# Restores the owning generation under the session lock, resolving each
# device's saved level before its automatic mode.
# Arguments:
#   ${1}: Owner PID.
#   ${2}: Owner deadline, if known.
# Reads the session and snapshot globals to check ownership and resume progress.
# Returns 1 on cleanup failure, with errors reported to stderr where available.
restore_bedtime_snapshot() (
  read_bedtime_snapshot && is_bedtime_snapshot_owned_by "${1}" "${2:-}" || return 0
  # A live bedtime may have inherited the override before taking ownership.
  if (read_session && [[ "${session_command}" == bedtime ]]); then return 0; fi
  local file has_display_failure=false has_keyboard_failure=false
  file="$(bedtime_snapshot_file)"
  [[ ! -L "${file}" && -f "${file}" ]] && exec 202>> "${file}" || return 1
  # A lone expected digit was written after its resource was resolved.
  if [[ "${has_torn_bedtime_checkpoint}" == true ]] && ! printf '\n' >&202; then
    print_error "Could not finish the bedtime brightness checkpoint."
    return 1
  fi
  if [[ "${bedtime_display}" != - && "${bedtime_completed}" != *1* ]]; then
    if restore_bedtime_level display "${bedtime_display}"; then
      record_bedtime_restoration 1 || return 1
    else
      has_display_failure=true
    fi
  fi
  if [[ "${bedtime_keyboard}" != - && "${bedtime_completed}" != *2* ]]; then
    if restore_bedtime_level keyboard "${bedtime_keyboard}" "${bedtime_keyboard_id}"; then
      record_bedtime_restoration 2 || return 1
    else
      has_keyboard_failure=true
    fi
  fi
  if [[ "${has_keyboard_failure}" == false && "${bedtime_keyboard_auto}" != - && "${bedtime_completed}" != *3* ]]; then
    if "${HOME}/dotfiles/bin/darwin/keyboard_light.sh" bedtime auto "${bedtime_keyboard_id}" "${bedtime_keyboard_auto}"; then
      record_bedtime_restoration 3 || return 1
    else
      print_error "Could not restore keyboard automatic brightness."
      has_keyboard_failure=true
    fi
  fi
  if [[ "${has_display_failure}" == false && "${bedtime_auto}" == enabled && "${bedtime_completed}" != *4* ]]; then
    if "${HOME}/dotfiles/bin/darwin/display_light.sh" auto enable; then
      record_bedtime_restoration 4 || return 1
    else
      print_error "Could not re-enable automatic brightness. Run \`display_light auto enable\`."
      has_display_failure=true
    fi
  fi
  [[ "${has_display_failure}" == false && "${has_keyboard_failure}" == false ]] || return 1
  if ! rm -f "${file}"; then
    print_error "Could not clear the bedtime brightness snapshot. Run \`lumos stop\`."
    return 1
  fi
  return 0
)

# Restores the ending generation's override or arranges one retry per marker.
# Arguments:
#   ${1}: End reason, unused by this hook.
#   ${2}: Owner PID.
#   ${3}: Owner deadline, if known.
# Returns 1 if the snapshot cannot be opened for retry.
on_bedtime_end() {
  local expiry="${3:-}" marker
  restore_bedtime_snapshot "${2}" "${expiry}" && return 0
  marker="$(bedtime_snapshot_file)"
  # Ownership transfer replaces this inode, so each owner gets one retry job.
  [[ ! -L "${marker}" && -f "${marker}" ]] || return 1
  exec 201< "${marker}" || return 1
  if flock_descriptor 201 6; then
    (
      trap '' HUP
      exec 200>&-
      /usr/bin/logger -t lumos "Could not restore bedtime brightness; Lumos will retry." || true
      while [[ -f "${marker}" ]] && (exec 201>&- && sleep 30); do
        (acquire_lock && restore_bedtime_snapshot "${2}" "${expiry}") && exit 0
      done
    ) < /dev/null > /dev/null 2>&1 &
  fi
  exec 201>&-
  return "${?}"
}

# Adopts the loaded snapshot for a live bedtime under the session lock.
# Arguments:
#   ${1}: Successor PID.
#   ${2}: Successor deadline.
#   ${3}: Optional predecessor PID.
#   ${4}: Predecessor deadline when `${3}` is supplied.
# Reads the session and snapshot fields to validate ownership. Returns 1
# if ownership cannot be confirmed or published.
adopt_bedtime_snapshot() {
  [[ -z "${3:-}" ]] || is_bedtime_snapshot_owned_by "${3}" "${4:-}" || return 1
  (read_session && [[ "${session_command} ${session_pid} ${session_value}" == "bedtime ${1} ${2}" ]]) || return 1
  if is_bedtime_snapshot_owned_by "${1}" "${2}"; then return 0; fi
  if ! write_bedtime_snapshot "${1}" "${2}" "${bedtime_auto}" "${bedtime_display}" \
    "${bedtime_keyboard}" "${bedtime_keyboard_auto}" "${bedtime_keyboard_id}" "${bedtime_completed}"; then
    print_error "Could not transfer bedtime brightness ownership; it will be restored."
    return 1
  fi
  return 0
}

# Transfers the original readings and checkpoints without changing the lights.
# Takes the same arguments as adopt_bedtime_snapshot. Absent or unreadable
# snapshots are left alone. Returns 1 if adoption of a loaded snapshot fails.
on_bedtime_transfer() {
  read_bedtime_snapshot || return 0
  adopt_bedtime_snapshot "${@}"
  return "${?}"
}

# Dims bedtime lights whose cleanup has yet to start for owner PID `${1}`
# and deadline `${2}`.
# Reads snapshot ownership and progress, and sets `bedtime_auto`,
# `bedtime_display`, `bedtime_keyboard`, `bedtime_keyboard_auto` and
# `bedtime_keyboard_id` when capturing fresh values.
# Reports unavailable settings and failed light writes to stderr.
on_bedtime_start() {
  local display_light="${HOME}/dotfiles/bin/darwin/display_light.sh"
  local keyboard_light="${HOME}/dotfiles/bin/darwin/keyboard_light.sh" keyboard_settings extra
  local completed=""
  if read_bedtime_snapshot; then
    adopt_bedtime_snapshot "${1}" "${2}" || return 0
    completed="${bedtime_completed}"
  else
    [[ "${?}" -eq 1 ]] || return 0
    if ! bedtime_auto="$("${display_light}" auto get)" || [[ ! "${bedtime_auto}" =~ ^(enabled|disabled)$ ]]; then
      print_error "Could not read automatic brightness; it was left unchanged."
      bedtime_auto=-
    fi
    if ! bedtime_display="$(read_bedtime_level display)"; then
      print_error "Could not read the display brightness; it was left unchanged."
      bedtime_display=-
    fi
    if ! keyboard_settings="$("${keyboard_light}" bedtime get 2> /dev/null)" \
      || [[ "${keyboard_settings}" == *$'\n'* ]] \
      || ! read -r bedtime_keyboard bedtime_keyboard_auto bedtime_keyboard_id extra <<< "${keyboard_settings}" \
      || [[ -n "${extra}" || "${bedtime_keyboard}" == - ]] \
      || ! is_valid_bedtime_keyboard "${bedtime_keyboard}" "${bedtime_keyboard_auto}" "${bedtime_keyboard_id}"; then
      print_error "Could not save restorable keyboard brightness settings; the keyboard was left unchanged."
      bedtime_keyboard=- bedtime_keyboard_auto=- bedtime_keyboard_id=-
    fi
    if ! write_bedtime_snapshot "${1}" "${2}" "${bedtime_auto}" "${bedtime_display}" \
      "${bedtime_keyboard}" "${bedtime_keyboard_auto}" "${bedtime_keyboard_id}"; then
      print_error "Could not save the bedtime brightness snapshot; brightness was left unchanged."
      return 0
    fi
  fi
  if [[ "${completed}" != *[14]* ]]; then
    if [[ "${bedtime_auto}" == enabled ]] && ! "${display_light}" auto disable; then
      print_error "Could not confirm automatic brightness was disabled; cleanup will still re-enable it."
    fi
    if [[ "${bedtime_display}" != - ]] && ! "${display_light}" set 0; then
      print_error "Could not dim the display."
    fi
  fi
  if [[ "${completed}" != *[23]* && "${bedtime_keyboard}" != - ]] && ! "${keyboard_light}" bedtime set "${bedtime_keyboard_id}" 0 2> /dev/null; then
    print_error "Could not dim the keyboard."
  fi
  return "${?}"
}
