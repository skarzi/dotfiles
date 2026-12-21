#!/usr/bin/env bash
# shellcheck shell=bash

set -eufo pipefail

# Reference: https://karabiner-elements.pqrs.org/docs/help/advanced-topics/set-environment-variables/

homebrew_bin="$(brew --prefix)/bin"
if [[ ! -d "${homebrew_bin}" ]]; then
  printf '%s\n' "Expected a Homebrew bin directory at ${homebrew_bin}." >&2
  exit 1
fi

config_dir='/Library/Application Support/org.pqrs/config'
environment_file="${config_dir}/karabiner_environment"

if [[ -L "${config_dir}" || -L "${environment_file}"
  || (-e "${environment_file}" && ! -f "${environment_file}") ]]; then
  printf '%s\n' "Expected a regular Karabiner environment file at ${environment_file}." >&2
  exit 1
fi

input=/dev/null
metadata='0644 wheel'
if [[ -f "${environment_file}" ]]; then
  input="${environment_file}"
  metadata="$(/usr/bin/stat -f '%Lp %g' "${input}")"
fi

updated="$(mktemp)"
trap 'rm -f -- "${updated}"' EXIT
awk -v homebrew_bin="${homebrew_bin}" '
  /^[[:space:]]*PATH[[:space:]]*=/ {
    has_path = 1
    value = $0
    sub(/^[^=]*=[[:space:]]*/, "", value)
    path = value
    sub(/[[:space:]]*(#.*)?$/, "", path)
    count = split(path, entries, ":")
    if (entries[1] != homebrew_bin) {
      $0 = "PATH=" homebrew_bin
      for (i = 1; i <= count; i++) {
        if (entries[i] != homebrew_bin)
          $0 = $0 ":" entries[i]
      }
      $0 = $0 substr(value, length(path) + 1)
    }
  }
  { print }
  END { if (!has_path) print "PATH=" homebrew_bin ":$PATH" }
' "${input}" > "${updated}"

if cmp -s "${updated}" "${environment_file}"; then
  exit 0
fi

read -r mode group <<< "${metadata}"
sudo /bin/mkdir -p "${config_dir}"
sudo /usr/bin/install -S -o root -g "${group}" -m "${mode}" "${updated}" "${environment_file}"

target="gui/${UID}/org.pqrs.service.agent.Karabiner-Console-User-Server"
if /bin/launchctl print "${target}" > /dev/null 2>&1; then
  /bin/launchctl kickstart -k "${target}"
fi
