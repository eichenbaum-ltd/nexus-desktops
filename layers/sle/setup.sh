#!/bin/bash
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# SUSE Linux Enterprise's apps and dash, over the GNOME layer's (which are
# Ubuntu's). Its wallpaper isn't shipped; see looks.list. Argument: the layer's
# root, mounted over the layers below it.
set -euo pipefail
root=$1

# Pidgin and Photos, if Ubuntu's archive still has them (GNOME has stopped
# making Photos): the dash goes without what's missing.
for package in pidgin gnome-photos; do
    chroot "$root" env DEBIAN_FRONTEND=noninteractive \
        apt-get install -y -qq --no-install-recommends "$package" </dev/null ||
        echo "warning: SUSE's $package isn't in Ubuntu's archive; its dash goes without it" >&2
done
chroot "$root" apt-get clean

# SUSE's dash (gio-branding-SLE, 15's and 16's): Firefox, Evolution, Pidgin,
# Photos, LibreOffice, Files and Help, with Mozilla's ID for Firefox (see
# wt-mozilla). An app that isn't here is left out by GNOME. After the GNOME
# layer's 00-windows-terminal, which it replaces.
cat >"$root/etc/dconf/db/local.d/10-sle" <<'DCONF'
[org/gnome/shell]
favorite-apps=['org.mozilla.firefox.desktop', 'org.gnome.Evolution.desktop', 'pidgin.desktop', 'org.gnome.Photos.desktop', 'libreoffice-startcenter.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Yelp.desktop']
DCONF
chroot "$root" dconf update

# Mail opens in Evolution, not Thunderbird, which SUSE doesn't have.
sed -i 's|=org\.mozilla\.thunderbird\.desktop$|=org.gnome.Evolution.desktop|' "$root/etc/xdg/mimeapps.list"

# No Thunderbird (wt-mozilla, in the base layer): a base built before it knew
# this desktop is taught here.
mozilla=$root/usr/local/bin/wt-mozilla
grep -q '"$desktop" = sle' "$mozilla" ||
    sed -i 's/if \[ "\$desktop" = fedora \] || \[ "\$desktop" = el \]; then/if [ "$desktop" = fedora ] || [ "$desktop" = el ] || [ "$desktop" = sle ]; then/' "$mozilla"
grep -q '"$desktop" = sle' "$mozilla" || {
    echo "error: couldn't keep Thunderbird off SUSE's desktop (wt-mozilla changed)" >&2
    exit 1
}
