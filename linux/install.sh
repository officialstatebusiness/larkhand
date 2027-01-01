#!/bin/sh
# Installs Larkhand for you only, in your home folder. Never needs root, downloads nothing and changes no settings.
set -eu

main() {
  [ "$(id -u)" != 0 ] || { echo "Please run this as yourself, not as root."; exit 1; }
  here=$(cd "$(dirname "$0")" && pwd)
  lib="$HOME/.local/lib/larkhand"
  bin="$HOME/.local/bin"
  share="${XDG_DATA_HOME:-$HOME/.local/share}"
  id=io.github.officialstatebusiness.Larkhand

  # In the download everything is side by side; in the source, shared/ and Web/ are one folder up.
  top=$here
  [ -d "$top/shared" ] || top=$(dirname "$here")
  { [ -f "$top/shared/commands.json" ] && [ -d "$top/Web" ]; } || { echo "Some of Larkhand's files are missing. Please unpack the download again."; exit 1; }

  if [ -e "$bin/larkhand" ] || [ -L "$bin/larkhand" ]; then
    [ "$(readlink "$bin/larkhand" || true)" = "$lib/bin/larkhand" ] ||
      { echo "There is already another program at $bin/larkhand, so nothing was installed."; exit 1; }
  fi

  # The new copy is made complete beside the old one, then swapped in.
  mkdir -p "$bin" "$HOME/.local/lib" "$share/applications" "$share/icons/hicolor/scalable/apps"
  rm -rf "$lib.new"
  mkdir -p "$lib.new/bin" "$lib.new/shared"
  cp -R "$here/larkhand" "$lib.new/larkhand"
  rm -rf "$lib.new/larkhand/__pycache__"
  cp -R "$top/Web" "$lib.new/Web"
  cp "$top/shared/commands.json" "$top/shared/words.json" "$lib.new/shared/"
  cp "$top/LICENSE" "$lib.new/LICENSE"
  cp "$here/bin/larkhand" "$lib.new/bin/larkhand"
  cp "$here/uninstall.sh" "$lib.new/uninstall.sh"
  chmod 755 "$lib.new/bin/larkhand" "$lib.new/uninstall.sh"
  rm -rf "$lib"
  mv "$lib.new" "$lib"
  ln -sf "$lib/bin/larkhand" "$bin/larkhand"

  cp "$here/share/larkhand.svg" "$share/icons/hicolor/scalable/apps/larkhand.svg"
  # The menu entry gets the full path, because ~/.local/bin is not searched on every system.
  command=$(printf '%s' "$lib/bin/larkhand" | sed 's/[\\"`$]/\\\\&/g; s/%/%%/g' | sed 's/[\\&|]/\\&/g')
  sed "s|@COMMAND@|\"$command\"|" "$here/share/$id.desktop" > "$share/applications/$id.desktop"

  echo "Larkhand is installed. Open it from your apps menu, or run: $bin/larkhand"
  echo "To remove it: $lib/uninstall.sh"
  python=${LARKHAND_PYTHON:-/usr/bin/python3}
  need() { "$python" -c "import gi; gi.require_version('$1', '$2')" >/dev/null 2>&1; }
  if ! need Gtk 3.0 || ! need Atspi 2.0 || ! need WebKit2 4.1; then
    echo
    echo "Something Larkhand uses is missing. Install these with your package manager:"
    echo "  Debian, Ubuntu, Mint:  python3-gi python3-gi-cairo gir1.2-gtk-3.0 gir1.2-atspi-2.0 gir1.2-webkit2-4.1"
    echo "  Fedora:                python3-gobject python3-cairo gtk3 at-spi2-core webkit2gtk4.1"
    echo "  Arch:                  python-gobject python-cairo gtk3 at-spi2-core webkit2gtk-4.1"
    echo "  openSUSE:              python3-gobject python3-gobject-Gdk python3-cairo typelib-1_0-Gtk-3_0 typelib-1_0-Atspi-2_0 typelib-1_0-WebKit2-4_1"
  fi
  echo "Listening needs a speech engine that you add yourself. Typing, hand and head control work without it."
}

main "$@"
