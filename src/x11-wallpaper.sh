# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# shellcheck shell=sh
# For the desktops that xrdp shows (Xfce, Cinnamon), sourced by their session
# files (xfce.sh, cinnamon.sh) after session.sh's find_wallpaper has run:
# replaces it, and finds the wallpaper again.
# The distribution's own wallpaper where wt-branding fetched it from its own
# packages (which then doesn't fetch looks.list's, the bundled one), as
# GNOME's session (gnome.sh, written by Terminal) takes it; the bundled one
# where it couldn't. A slideshow (wallpaper.xml: Rocky's and Oracle Linux's)
# by its first picture: Cinnamon and Xfce don't show GNOME's.
x11_release=
# shellcheck disable=SC1091
[ -r /host/etc/os-release ] && x11_release=$(. /host/etc/os-release && printf '%s' "${VERSION_ID:-}")
case $x11_release in
'' | *[!0-9.]* | [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]*) x11_release=rolling ;;
esac
# shellcheck disable=SC2154 # session.sh's
x11_branding=$backgrounds/branding/$x11_release
x11_looks_key=$key

# The picture of wallpaper file $1. In GNOME's XML, a <file> holds either
# the picture or, as Kali's and Debian's do, a <size> for each resolution,
# each holding one: of those, the one shaped most like a 16:9 screen (not
# Debian's ultrawide 2520x1080, which would be cropped), the largest where
# several are; or else the first picture.
x11_picture() {
    case $1 in
    *.xml)
        sized=$(sed -n 's|.*<size[^>]*width="\([0-9]*\)"[^>]*height="\([0-9]*\)"[^>]*>\([^<]*\)</size>.*|\1 \2 \3|p' "$1" |
            awk '$2 > 0 { d = $1 / $2 - 16 / 9; if (d < 0) d = -d; printf "%.4f %d %s\n", d, $1, $0 }' |
            sort -k1,1n -k2,2nr | head -n 1 | cut -d' ' -f5-)
        if [ -n "$sized" ]; then
            printf '%s\n' "$sized"
        else
            sed -n 's|.*<file>\([^<]*\)</file>.*|\1|p' "$1" | head -n 1
        fi
        ;;
    *) printf '%s\n' "$1" ;;
    esac
}

# session.sh's, replaced. Sets key, which names what was applied (session.sh's
# state).
find_wallpaper() {
    if [ -f "$x11_branding/done" ]; then
        for file in "$x11_branding"/wallpaper.*; do
            picture=$(x11_picture "$file")
            [ -f "$picture" ] || continue
            key=branding-$x11_release
            WALLPAPER=$picture
            WALLPAPER_DARK=$picture
            for dark in "$x11_branding"/wallpaper-dark.*; do
                dark=$(x11_picture "$dark")
                [ ! -f "$dark" ] || WALLPAPER_DARK=$dark
            done
            return 0
        done
    elif [ ! -e "$backgrounds/branding/failed-$x11_release" ]; then
        # Still being fetched: session.sh looks again.
        key=branding-$x11_release
        return 1
    fi
    key=$x11_looks_key
    [ -n "$key" ] || return 1
    for file in "$backgrounds/$key".*; do
        if [ -f "$file" ]; then
            WALLPAPER=$file
            WALLPAPER_DARK=$file
            for dark in "$backgrounds/$key"-dark.*; do
                [ ! -f "$dark" ] || WALLPAPER_DARK=$dark
            done
            return 0
        fi
    done
    return 1
}
# shellcheck disable=SC2034 # session.sh's
WALLPAPER='' WALLPAPER_DARK=''
find_wallpaper

