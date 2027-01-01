#!/bin/sh
# Removes Larkhand.
#   --purge   also delete its settings and the speech engine you added for it
set -eu

main() {
  purge=no
  for a in "$@"; do
    case $a in
      --purge) purge=yes ;;
      *) echo "Options: --purge"; exit 2 ;;
    esac
  done
  [ "$(id -u)" != 0 ] || { echo "Please run this as yourself, not as root."; exit 1; }
  lib="$HOME/.local/lib/larkhand"
  share="${XDG_DATA_HOME:-$HOME/.local/share}"
  config="${XDG_CONFIG_HOME:-$HOME/.config}"

  if [ "$(readlink "$HOME/.local/bin/larkhand" 2>/dev/null || true)" = "$lib/bin/larkhand" ]; then rm -f "$HOME/.local/bin/larkhand"; fi
  rm -rf "$lib"
  rm -f "$share/applications/io.github.officialstatebusiness.Larkhand.desktop" "$share/icons/hicolor/scalable/apps/larkhand.svg"
  if [ "$purge" = yes ]; then
    rm -rf "$config/larkhand" "$share/larkhand"
    echo "Larkhand, its settings and its speech folder are removed."
  else
    echo "Larkhand is removed. Your settings stay in $config/larkhand, and any speech engine you added in $share/larkhand (--purge deletes both)."
  fi
  echo "If its window is still open, close it with Quit."
}

main "$@"
