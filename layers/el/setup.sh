#!/bin/bash
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# Enterprise Linux's apps and dash (AlmaLinux, Rocky Linux, Oracle Linux),
# over the Fedora layer's, which
# they share their GNOME with. Their wallpapers aren't shipped; see
# looks.list. Argument: the layer's root, mounted over the layers below it.
set -euo pipefail
root=$1

# 10's dash (AlmaLinux 10's gnome-shell): Firefox, Calendar, Files, Software,
# Terminal, Text Editor and Calculator, less Software. After the Fedora
# layer's 10-fedora, which it replaces. 9's and 8's: see session.sh.
cat >"$root/etc/dconf/db/local.d/20-el" <<'DCONF'
[org/gnome/shell]
favorite-apps=['org.mozilla.firefox.desktop', 'org.gnome.Calendar.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Ptyxis.desktop', 'org.gnome.TextEditor.desktop', 'org.gnome.Calculator.desktop']
DCONF
chroot "$root" dconf update

# Back in the app grid: Rhythmbox, which Fedora has none of but 8's dash has.
file=$root/usr/share/applications/org.gnome.Rhythmbox3.desktop
[ -e "$file" ] && sed -i '/^NoDisplay=true$/d' "$file"
