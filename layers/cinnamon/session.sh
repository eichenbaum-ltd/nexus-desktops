# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# shellcheck shell=sh
# Cinnamon's session, on X11 (xorgxrdp's server), shown by xrdp; sourced by
# session.sh, which says what these define. xrdp-sesman starts it (startwm.sh)
# once Terminal has logged in with the desktop's one-time secret (wt-auth).
XDG_CURRENT_DESKTOP=X-Cinnamon
DESKTOP_SESSION=cinnamon
# startwm.sh says wayland, which is GNOME's.
XDG_SESSION_TYPE=x11
export XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE

apply_look() {
    case $LOOK in
    ubuntu)
        # Mint-Y-Yaru: Mint-Y-Dark in Ubuntu's colours, with Yaru's cursor.
        gsettings set org.cinnamon.desktop.interface gtk-theme Mint-Y-Yaru
        gsettings set org.cinnamon.desktop.wm.preferences theme Mint-Y-Yaru
        gsettings set org.cinnamon.theme name Mint-Y-Yaru
        gsettings set org.cinnamon.desktop.interface icon-theme Mint-Y-Yaru
        gsettings set org.cinnamon.desktop.interface cursor-theme Yaru
        gsettings set org.gnome.desktop.interface gtk-theme Mint-Y-Yaru
        gsettings set org.gnome.desktop.interface icon-theme Mint-Y-Yaru
        gsettings set org.gnome.desktop.interface cursor-theme Yaru
        gsettings set org.gnome.desktop.interface color-scheme prefer-dark
        ;;
    *)
        gsettings set org.cinnamon.desktop.interface icon-theme Mint-Y
        gsettings set org.cinnamon.desktop.interface cursor-theme Bibata-Modern-Classic
        gsettings set org.gnome.desktop.interface icon-theme Mint-Y
        gsettings set org.gnome.desktop.interface cursor-theme Bibata-Modern-Classic
        if [ "$SCHEME" = dark ]; then
            gsettings set org.cinnamon.desktop.interface gtk-theme Adwaita-dark
            gsettings set org.gnome.desktop.interface color-scheme prefer-dark
        fi
        ;;
    esac
    [ -z "$COLOUR" ] || gsettings set org.cinnamon.desktop.background primary-color "$COLOUR"
}

apply_wallpaper() {
    if [ "$SCHEME" = dark ] && [ -n "$WALLPAPER_DARK" ]; then
        gsettings set org.cinnamon.desktop.background picture-uri "file://$WALLPAPER_DARK"
    else
        gsettings set org.cinnamon.desktop.background picture-uri "file://$WALLPAPER"
    fi
    gsettings set org.cinnamon.desktop.background picture-options zoom
}

# The distribution's own wallpaper, or the bundled one (the xrdp layer's
# x11-wallpaper.sh, which Xfce's session uses too).
# shellcheck disable=SC1091
. /usr/share/wt-desktop/x11-wallpaper.sh

start_desktop() {
    xdg-user-dirs-update >/dev/null 2>&1
    # The session lasts as long as cinnamon-session: Log Out ends it, and
    # with it xrdp's session, which closes the connection, and the window in
    # Terminal.
    cinnamon-session --session cinnamon
}
