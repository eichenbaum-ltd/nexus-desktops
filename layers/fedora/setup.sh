#!/bin/bash
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# Fedora Workstation's apps and dash, over the GNOME layer's (which are
# Ubuntu's). Its wallpapers aren't shipped; see looks.list. Argument: the
# layer's root, mounted over the layers below it.
set -euo pipefail
root=$1

# Fedora's dash: Firefox, Calendar, Files, Software, Text Editor and
# Calculator, less Software (see packages).
cat >"$root/etc/dconf/db/local.d/10-fedora" <<'DCONF'
[org/gnome/shell]
favorite-apps=['org.mozilla.firefox.desktop', 'org.gnome.Calendar.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.TextEditor.desktop', 'org.gnome.Calculator.desktop']
DCONF
chroot "$root" dconf update

# What Fedora doesn't have, kept out of the app grid: they stay installed, as
# the apps Fedora does have need some of them (Ubuntu's Impress brings Draw
# and the Start Center). A music player (Fedora has none), LibreOffice's Draw
# and Start Center (Fedora's LibreOffice is Writer, Calc and Impress), and
# Ubuntu's Language Support.
for entry in libreoffice-draw libreoffice-startcenter org.gnome.Rhythmbox3 gnome-language-selector; do
    file=$root/usr/share/applications/$entry.desktop
    [ -e "$file" ] || continue
    sed -i -e '/^NoDisplay=/d' -e '/^Hidden=/d' -e '0,/^\[Desktop Entry\]$/s//[Desktop Entry]\nNoDisplay=true/' "$file"
done
