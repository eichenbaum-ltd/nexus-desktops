# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# shellcheck shell=sh
# Xfce's session, on X11 (xorgxrdp's server), shown by xrdp; sourced by
# session.sh, which says what these define. xrdp-sesman starts it (startwm.sh)
# once Terminal has logged in with the desktop's one-time secret (wt-auth).
XDG_CURRENT_DESKTOP=XFCE
DESKTOP_SESSION=xfce
# startwm.sh says wayland, which is GNOME's.
XDG_SESSION_TYPE=x11
export XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE

# The settings of each of xorgxrdp's monitors (rdp0, rdp1, ...: the first is
# the one a single window has), workspace 0.
xfce_backdrops() {
    for monitor in rdp0 rdp1 rdp2 rdp3; do
        printf '/backdrop/screen0/monitor%s/workspace0\n' "$monitor"
    done
}

# Once: a desktop that had Xfce's former look (Greybird, its own backdrop,
# Xfce's default panel) starts again from Kali's, with the look and wallpaper
# applied afresh (session.sh's state).
if [ ! -e "$XDG_CONFIG_HOME/applied/xfce-kali-look" ]; then
    if ls "$XDG_CONFIG_HOME/applied"/xfce-* >/dev/null 2>&1; then
        rm -f "$XDG_CONFIG_HOME/applied"/xfce-*
        for channel in xfce4-panel xsettings xfwm4 xfce4-desktop; do
            rm -f "$XDG_CONFIG_HOME/xfce4/xfconf/xfce-perchannel-xml/$channel.xml"
        done
        rm -rf "$XDG_CONFIG_HOME/xfce4/panel"
    fi
    mkdir -p "$XDG_CONFIG_HOME/applied" && : >"$XDG_CONFIG_HOME/applied/xfce-kali-look"
fi

# Kali's look (the layer's defaults: see setup.sh), in Yaru's orange for
# Ubuntu (Kali's and Flat-Remix's orange ones, recoloured), and the
# distribution's logo on
# the menu button where Flat-Remix has one (Kali's on Kali's only).
apply_look() {
    theme=Kali-Dark icons=Flat-Remix-Blue-Dark
    case $LOOK in
    ubuntu | ubuntu-*)
        theme=Kali-Orange-Dark icons=Flat-Remix-Orange-Dark
        # The panel's CPU graph in it too: #FF7446.
        xfconf-query -c xfce4-panel -p /plugins/plugin-13/foreground-1 -n \
            -t double -s 1 -t double -s 0.4549019607843137 \
            -t double -s 0.27450980392156865 -t double -s 1
        ;;
    esac
    xfconf-query -c xsettings -p /Net/ThemeName -n -t string -s "$theme"
    xfconf-query -c xsettings -p /Net/IconThemeName -n -t string -s "$icons"
    xfconf-query -c xfwm4 -p /general/theme -n -t string -s "$theme"

    # The distribution's colour (looks.list's; Kali's navy if it has none)
    # behind the wallpaper, and in its place until it's come: Xfce's desktop
    # draws nothing at all, not even its icons, with no backdrop set.
    colour=${COLOUR:-#0b1622}
    hex=${colour#\#}
    # shellcheck disable=SC2046
    set -- $(for at in 1 3 5; do
        printf '%d\n' "0x$(printf '%s' "$hex" | cut -c"$at-$((at + 1))")"
    done | awk '{ printf "%.4f ", $1 / 255 }')
    for backdrop in $(xfce_backdrops); do
        xfconf-query -c xfce4-desktop -p "$backdrop/color-style" -n -t int -s 0
        xfconf-query -c xfce4-desktop -p "$backdrop/rgba1" -n \
            -t double -s "$1" -t double -s "$2" -t double -s "$3" -t double -s 1
        # 0: no picture yet (apply_wallpaper's).
        xfconf-query -c xfce4-desktop -p "$backdrop/image-style" -n -t int -s 0
    done

    # Flat-Remix's names for them.
    case ${LOOK%%-*} in
    arch) logo=archlinux ;;
    opensuse | sles) logo=opensuse ;;
    *) logo=${LOOK%%-*} ;;
    esac
    if [ -f "/usr/share/icons/Flat-Remix-Blue-Dark/apps/scalable/distributor-logo-$logo.svg" ]; then
        xfconf-query -c xfce4-panel -p /plugins/plugin-1/button-icon -n -t string -s "distributor-logo-$logo"
    fi
}

# The distribution's own wallpaper, or the bundled one (the xrdp layer's
# x11-wallpaper.sh), its dark one where it has one: Kali's look is dark.
# shellcheck disable=SC1091
. /usr/share/wt-desktop/x11-wallpaper.sh

apply_wallpaper() {
    for backdrop in $(xfce_backdrops); do
        xfconf-query -c xfce4-desktop -p "$backdrop/last-image" -n -t string -s "$WALLPAPER_DARK" || return 1
        # 5: zoomed, to fill the screen.
        xfconf-query -c xfce4-desktop -p "$backdrop/image-style" -n -t int -s 5
    done
}

start_desktop() {
    xdg-user-dirs-update >/dev/null 2>&1
    # The session lasts as long as xfce4-session: Log Out ends it, and with
    # it xrdp's session, which closes the connection, and the window in
    # Terminal.
    xfce4-session
}
