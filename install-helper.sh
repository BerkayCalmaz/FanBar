#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"

helper_path=/usr/local/libexec/smcfan
sudoers_path=/etc/sudoers.d/fanbar
script_path=$0

usage() {
  echo "usage: sudo $script_path install|uninstall" >&2
  exit 2
}

[[ $# -eq 1 ]] || usage
[[ $EUID -eq 0 ]] || { echo "Run with sudo: sudo $script_path $1" >&2; exit 1; }

case $1 in
  install)
    [[ -n ${SUDO_USER:-} ]] || { echo "SUDO_USER is not set; run this through sudo from your own account." >&2; exit 1; }
    [[ -x build/smcfan ]] || { echo "build/smcfan is missing; run ./build.sh first." >&2; exit 1; }

    mkdir -p "${helper_path:h}"
    install -o root -g wheel -m 755 build/smcfan "$helper_path"

    staged_rule=$(mktemp)
    trap 'rm -f "$staged_rule"' EXIT
    echo "$SUDO_USER ALL=(root) NOPASSWD: $helper_path max, $helper_path auto, $helper_path pct *" > "$staged_rule"
    visudo -cf "$staged_rule"
    install -o root -g wheel -m 440 "$staged_rule" "$sudoers_path"

    echo "Installed $helper_path and $sudoers_path"
    ;;
  uninstall)
    if [[ -x $helper_path ]]; then
      "$helper_path" auto > /dev/null
      echo "Fans are back on automatic control."
    fi
    rm -f "$helper_path" "$sudoers_path"
    echo "Removed $helper_path and $sudoers_path"
    ;;
  *)
    usage
    ;;
esac
