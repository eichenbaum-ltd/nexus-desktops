#!/bin/bash
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# Ubuntu's look, with all of Yaru's accent colours (Settings > Appearance).
# Its wallpapers aren't shipped; see looks.list. Argument: the layer's root.
set -euo pipefail
root=$1

# Ubuntu's aubergine terminal, which the GNOME layer below swaps for GNOME's
# palette (Ptyxis' profile there is Terminal's own, not Ubuntu's default one).
cat >"$root/etc/dconf/db/local.d/10-ubuntu" <<'DCONF'
[org/gnome/Ptyxis/Profiles/77696e646f77737465726d696e616c00]
palette='Ubuntu'
DCONF
chroot "$root" dconf update

# Ubuntu's Settings > Background offers Ubuntu's wallpapers only (fetched; see
# wallpapers.list), not GNOME's, which the layer below has for plain GNOME.
chroot "$root" dpkg-query -L gnome-backgrounds | grep '^/usr/share/gnome-background-properties/.*\.xml$' |
    while read -r list; do
        rm -f "$root$list"
    done
