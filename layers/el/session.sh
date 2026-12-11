# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# shellcheck shell=sh
# Enterprise Linux's session (AlmaLinux, Rocky Linux, Oracle Linux): GNOME's, from the layers below, with the
# dash of the distribution's own major release, and its music player: 10's
# dash is the system default (setup.sh); 9's and 8's are set here, once, as a
# user's own changes are theirs to keep. 10 has no music player, 9 has GNOME
# Music and 8 Rhythmbox: the others are hidden, for this user only. Each without Software, as on the Fedora layer, and with
# what this desktop has in place of what it doesn't: no Evolution or
# Shotwell for 8, and Ptyxis for GNOME Terminal.
. /usr/share/wt-desktop/gnome.sh

el_major=
# shellcheck disable=SC1091
[ -r /host/etc/os-release ] && el_major=$(. /host/etc/os-release && printf '%s' "${VERSION_ID%%.*}")
case $el_major in
9) el_dash="['org.mozilla.firefox.desktop', 'org.gnome.Calendar.desktop', 'org.gnome.Music.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Yelp.desktop', 'org.gnome.Ptyxis.desktop']" ;;
8) el_dash="['org.mozilla.firefox.desktop', 'org.gnome.Rhythmbox3.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Yelp.desktop', 'org.gnome.Ptyxis.desktop']" ;;
*) el_dash= ;;
esac
if [ -n "$el_dash" ] && [ ! -e "$XDG_CONFIG_HOME/applied/el-dash-$el_major" ]; then
    mkdir -p "$XDG_CONFIG_HOME/applied"
    gsettings set org.gnome.shell favorite-apps "$el_dash" >/dev/null 2>&1 &&
        : >"$XDG_CONFIG_HOME/applied/el-dash-$el_major"
fi

case $el_major in
9) el_hide=org.gnome.Rhythmbox3 ;;
8) el_hide=org.gnome.Music ;;
*) el_hide='org.gnome.Rhythmbox3 org.gnome.Music' ;;
esac
if [ ! -e "$XDG_CONFIG_HOME/applied/el-apps-$el_major" ]; then
    el_apps=${XDG_DATA_HOME:-$HOME/.local/share}/applications
    mkdir -p "$el_apps" "$XDG_CONFIG_HOME/applied"
    for el_app in $el_hide; do
        [ -e "$el_apps/$el_app.desktop" ] || printf '[Desktop Entry]\nHidden=true\n' >"$el_apps/$el_app.desktop"
    done
    : >"$XDG_CONFIG_HOME/applied/el-apps-$el_major"
fi
