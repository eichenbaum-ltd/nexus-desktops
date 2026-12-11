#!/bin/sh
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# The second half of the bundled desktop's session (see startwm.sh), run on
# the session's own D-Bus. Gives the desktop the distribution's look the first
# time, then starts it.
#
# /usr/share/wt-desktop/$DESKTOP.sh comes with the desktop's layer and
# defines apply_look, apply_wallpaper and start_desktop, which use SCHEME
# (light or dark), COLOUR (the background's, as #rrggbb), WALLPAPER and
# WALLPAPER_DARK (the same file, if there's no dark one).

# shellcheck disable=SC2034 # used by $DESKTOP.sh
SCHEME=light COLOUR='' WALLPAPER='' WALLPAPER_DARK=''
# shellcheck disable=SC2046
set -- $(awk -v id="$LOOK" '$1 == id { print $2, $3; exit }' /usr/share/wt-desktop/looks.list)
# shellcheck disable=SC2034
[ $# -lt 2 ] || { SCHEME=$1 COLOUR=$2; }

# Fetched by wt-wallpaper as the desktop starts, the first time, as
# <look>-<hash> (and <look>-<hash>-dark for dark mode, if it has one).
backgrounds=/usr/share/backgrounds/wt
# shellcheck disable=SC2046
set -- $(awk -v id="$LOOK" '$1 == id && $4 != "-" && $5 != "-" { print $5; exit }' /usr/share/wt-desktop/looks.list)
key=
[ $# -eq 0 ] || key=$LOOK-$(printf '%.8s' "$1")
find_wallpaper() {
    [ -n "$key" ] || return 1
    for file in "$backgrounds/$key".*; do
        if [ -f "$file" ]; then
            WALLPAPER=$file
            WALLPAPER_DARK=$file
            for dark in "$backgrounds/$key"-dark.*; do
                [ -f "$dark" ] && WALLPAPER_DARK=$dark
            done
            return 0
        fi
    done
    return 1
}
find_wallpaper

# shellcheck disable=SC1090
. "/usr/share/wt-desktop/$DESKTOP.sh"

# The session bus (dbus-run-session, in startwm.sh) started before the
# desktop's file above said which desktop this is, and what it starts on
# demand has the bus's environment, not this one. Without XDG_CURRENT_DESKTOP,
# xdg-desktop-portal finds no backend for its Settings portal, so GTK and
# libadwaita applications don't follow the desktop's dark style or accent
# colour (Ubuntu's libadwaita falls back to orange). Before anything can
# start the portal.
dbus-update-activation-environment XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE \
    XDG_CONFIG_HOME XDG_DATA_DIRS ${GNOME_SHELL_SESSION_MODE:+GNOME_SHELL_SESSION_MODE} >/dev/null 2>&1

# Each once, so that the user's own changes stay.
state=$XDG_CONFIG_HOME/applied
mkdir -p "$state"
if [ ! -e "$state/$DESKTOP-$LOOK" ]; then
    apply_look >/dev/null 2>&1
    : >"$state/$DESKTOP-$LOOK"
fi
if [ -n "$key" ] && [ ! -e "$state/$DESKTOP-$key-wallpaper" ]; then
    if [ -n "$WALLPAPER" ]; then
        apply_wallpaper >/dev/null 2>&1 && : >"$state/$DESKTOP-$key-wallpaper"
    else
        # Still coming: shown when it's here, rather than holding up the
        # desktop for it.
        (
            tries=0
            while [ "$tries" -lt 300 ]; do
                sleep 2
                if find_wallpaper; then
                    apply_wallpaper && : >"$state/$DESKTOP-$key-wallpaper"
                    exit
                fi
                tries=$((tries + 1))
            done
        ) </dev/null >/dev/null 2>&1 &
    fi
fi

start_desktop
