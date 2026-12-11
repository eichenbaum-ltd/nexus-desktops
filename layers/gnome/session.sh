# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# shellcheck shell=sh
# GNOME's session, headless on Wayland and shown by GNOME's own Remote Desktop
# server; sourced by session.sh, which says what these
# define. namespace_setup in WslEnhancedSession.cpp leaves the login and the
# certificate in $XDG_RUNTIME_DIR/rdp, and the port in WT_RDP_PORT.
XDG_CURRENT_DESKTOP=GNOME
DESKTOP_SESSION=gnome
export XDG_CURRENT_DESKTOP DESKTOP_SESSION

apply_look() {
    [ "$SCHEME" != dark ] || gsettings set org.gnome.desktop.interface color-scheme prefer-dark
    [ -z "$COLOUR" ] || gsettings set org.gnome.desktop.background primary-color "$COLOUR"
}

apply_wallpaper() {
    gsettings set org.gnome.desktop.background picture-uri "file://$WALLPAPER" &&
        gsettings set org.gnome.desktop.background picture-uri-dark "file://$WALLPAPER_DARK" &&
        gsettings set org.gnome.desktop.background picture-options zoom
}

# Nexus Terminal: the distribution's own look, as wt-branding fetched it from
# its own packages (see wt-branding in WslEnhancedSession.cpp), in place of
# Terminal's bundled one (looks.list) where it has one: its wallpaper here,
# its dock, colours and theme once the shell is up (start_desktop). The
# first time, while it's still being fetched, each is applied when it comes.
# Where it can't be had (wt-branding failed, or the distribution names no
# wallpaper), the bundled one, as before. Each once, so the user's own
# changes stay.
wt_release=
# shellcheck disable=SC1091
[ -r /host/etc/os-release ] && wt_release=$(. /host/etc/os-release && printf '%s' "${VERSION_ID:-}")
case $wt_release in
'' | *[!0-9.]* | [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]*) wt_release=rolling ;;
esac
wt_branding=/usr/share/backgrounds/wt/branding/$wt_release
wt_failed=${wt_branding%/*}/failed-$wt_release
# shellcheck disable=SC2154 # session.sh's
wt_looks_key=$key

# session.sh's find_wallpaper, for the bundled wallpaper.
wt_bundled_wallpaper() {
    key=$wt_looks_key
    [ -n "$key" ] || return 1
    # shellcheck disable=SC2154 # session.sh's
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

# session.sh's, replaced: the distribution's own, or the bundled one. Sets
# key, which names what was applied (session.sh's state).
find_wallpaper() {
    if [ -f "$wt_branding/done" ]; then
        for file in "$wt_branding"/wallpaper.*; do
            [ -f "$file" ] || continue
            key=branding-$wt_release
            WALLPAPER=$file
            WALLPAPER_DARK=$file
            for dark in "$wt_branding"/wallpaper-dark.*; do
                [ -f "$dark" ] && WALLPAPER_DARK=$dark
            done
            return 0
        done
    elif [ ! -e "$wt_failed" ]; then
        key=branding-$wt_release
        return 1
    fi
    wt_bundled_wallpaper
}
# shellcheck disable=SC2034 # session.sh's
WALLPAPER='' WALLPAPER_DARK=''
find_wallpaper

# Another app for the same job where this desktop doesn't have app $1, as
# the distribution names it.
wt_instead() {
    case $1 in
    org.gnome.Terminal.desktop | gnome-terminal.desktop | org.gnome.Console.desktop) echo org.gnome.Ptyxis.desktop ;;
    org.gnome.gedit.desktop | gedit.desktop) echo org.gnome.TextEditor.desktop ;;
    org.gnome.eog.desktop | eog.desktop | org.gnome.Photos.desktop | shotwell.desktop | org.gnome.Shotwell.desktop) echo org.gnome.Loupe.desktop ;;
    org.gnome.Totem.desktop | totem.desktop) echo org.gnome.Showtime.desktop ;;
    org.gnome.Evince.desktop | evince.desktop) echo org.gnome.Papers.desktop ;;
    rhythmbox.desktop | org.gnome.Music.desktop) echo org.gnome.Rhythmbox3.desktop ;;
    yelp.desktop) echo org.gnome.Yelp.desktop ;;
    nautilus.desktop) echo org.gnome.Nautilus.desktop ;;
    gnome-control-center.desktop) echo org.gnome.Settings.desktop ;;
    gnome-calculator.desktop) echo org.gnome.Calculator.desktop ;;
    esac
}

# App $1 shown again, where a layer hid it for this user (the el layer's
# session.sh hides the music player a release doesn't have), as the
# distribution's own dock has it. Only such a stub: a user's own is theirs.
wt_unhide() {
    wt_stub=${XDG_DATA_HOME:-$HOME/.local/share}/applications/$1
    [ -f "$wt_stub" ] && [ "$(cat "$wt_stub")" = "$(printf '[Desktop Entry]\nHidden=true')" ] && rm -f "$wt_stub"
    return 0
}

# App $1's name in this desktop, if it has it or one for the same job: the
# runtime's, or the distribution's own (as wt-host-, in startwm.sh's menu).
# Firefox and Thunderbird are wt-mozilla's, which may still be fetching them.
wt_app() {
    case $1 in
    firefox.desktop | firefox-esr.desktop | firefox_firefox.desktop | MozillaFirefox.desktop | mozilla-firefox.desktop | org.mozilla.firefox.desktop | org.mozilla.Firefox.desktop)
        echo org.mozilla.firefox.desktop
        return 0
        ;;
    thunderbird.desktop | thunderbird_thunderbird.desktop | org.mozilla.Thunderbird.desktop | MozillaThunderbird.desktop | mozilla-thunderbird.desktop | org.mozilla.thunderbird.desktop | net.thunderbird.Thunderbird.desktop)
        case $DESKTOP in fedora | el | sle) return 1 ;; esac
        echo org.mozilla.thunderbird.desktop
        return 0
        ;;
    esac
    for wt_candidate in "$1" $(wt_instead "$1"); do
        wt_old_ifs=$IFS
        IFS=:
        for wt_data in $XDG_DATA_DIRS; do
            if [ -n "$wt_data" ] && [ -f "$wt_data/applications/$wt_candidate" ]; then
                IFS=$wt_old_ifs
                wt_unhide "$wt_candidate"
                echo "$wt_candidate"
                return 0
            fi
        done
        IFS=$wt_old_ifs
    done
    if [ -f "$XDG_RUNTIME_DIR/share/applications/wt-host-$1" ]; then
        echo "wt-host-$1"
        return 0
    fi
    return 1
}

# The distribution's dock, colours and theme; false until they're fetched.
wt_apply_branding() {
    [ -f "$wt_branding/done" ] || return 1
    # -4: again once, for the apps a layer hid that the dock wants, the
    # themes fetched since, and Firefox as Rocky names it.
    wt_stamp=$XDG_CONFIG_HOME/applied/branding-$wt_release-4
    [ ! -e "$wt_stamp" ] || return 0
    while read -r wt_schema wt_key wt_value; do
        case "$wt_schema $wt_key" in
        "org.gnome.shell favorite-apps")
            # The apps this desktop has (or has another for), in its order.
            wt_apps=''
            for wt_app in $(printf '%s\n' "$wt_value" | grep -o "[^'\"[:space:],]*\.desktop"); do
                wt_here=$(wt_app "$wt_app") || continue
                case " $wt_apps " in *" $wt_here "*) continue ;; esac
                wt_apps="$wt_apps $wt_here"
            done
            [ -n "$wt_apps" ] || continue
            # shellcheck disable=SC2086
            wt_value="[$(printf "'%s', " $wt_apps | sed 's/, $//')]"
            ;;
        "org.gnome.desktop.interface gtk-theme")
            # Not the distribution's window theme: every app looks alike,
            # as GNOME's (see wt-branding).
            continue
            ;;
        "org.gnome.desktop.interface icon-theme" | "org.gnome.desktop.interface cursor-theme")
            wt_theme=$(printf '%s' "$wt_value" | tr -d "'\"")
            [ -d "/usr/share/icons/$wt_theme" ] || [ -d "/usr/share/backgrounds/wt/share/icons/$wt_theme" ] || continue
            ;;
        esac
        gsettings set "$wt_schema" "$wt_key" "$wt_value" >/dev/null 2>&1
    done <"$wt_branding/settings"
    mkdir -p "${wt_stamp%/*}" && : >"$wt_stamp"
}

# What gnome-session would start through systemd, which isn't here: the
# settings daemons that matter on a remote screen (not power, colour,
# printers, smart cards, tablets or radios).
settings_daemons='a11y-settings datetime housekeeping keyboard media-keys screensaver-proxy sound xsettings'

# Whether GNOME Shell, process $1, is on the session bus within $2 seconds;
# false as soon as it exits.
shell_started() {
    end=$(($(date +%s) + $2))
    while :; do
        gdbus wait --session --timeout 1 org.gnome.Shell >/dev/null 2>&1 && return 0
        kill -0 "$1" 2>/dev/null || return 1
        [ "$(date +%s)" -lt "$end" ] || return 1
        sleep 0.2
    done
}

# Settings that name a theme this desktop doesn't have, put back to the
# defaults (Yaru, on Ubuntu): GNOME would otherwise fall back to its bare
# theme and icons. Before Cinnamon had settings of its own (startwm.sh), it
# wrote its Mint-Y-Yaru here; and a theme the user installed and removed
# does the same.
forget_missing_themes() {
    for key in gtk-theme:themes:gtk-3.0 icon-theme:icons:index.theme cursor-theme:icons:cursors; do
        name=$(gsettings get org.gnome.desktop.interface "${key%%:*}" 2>/dev/null | sed "s/^'//; s/'$//")
        [ -n "$name" ] || continue
        rest=${key#*:}
        found=
        for dir in "$HOME/.local/share" "$HOME" $(printf '%s' "$XDG_DATA_DIRS" | tr ':' ' '); do
            for kind in "${rest%%:*}" ".${rest%%:*}"; do
                [ -e "$dir/$kind/$name/${rest#*:}" ] && found=1
            done
        done
        [ -n "$found" ] || gsettings reset org.gnome.desktop.interface "${key%%:*}"
    done
}

start_desktop() {
    forget_missing_themes
    rdp=$XDG_RUNTIME_DIR/rdp
    gsettings set org.gnome.desktop.remote-desktop.rdp tls-cert "$rdp/tls.crt"
    gsettings set org.gnome.desktop.remote-desktop.rdp tls-key "$rdp/tls.key"
    gsettings set org.gnome.desktop.remote-desktop.rdp view-only false
    gsettings set org.gnome.desktop.remote-desktop.rdp.headless port "$WT_RDP_PORT"
    gsettings set org.gnome.desktop.remote-desktop.rdp.headless negotiate-port false
    gsettings set org.gnome.desktop.remote-desktop.rdp.headless enable true

    gnome-keyring-daemon --start --components=secrets,pkcs11 >/dev/null 2>&1
    xdg-user-dirs-update >/dev/null 2>&1

    # The extension that hides the screen-sharing indicator, on even where
    # the user's settings list extensions of their own (which replace the
    # default list rather than adding to it).
    extensions=$(gsettings get org.gnome.shell enabled-extensions 2>/dev/null)
    case $extensions in
    *"'wt-session@windows-terminal'"*) ;;
    *"['"*) gsettings set org.gnome.shell enabled-extensions "${extensions%]}, 'wt-session@windows-terminal']" ;;
    *) gsettings set org.gnome.shell enabled-extensions "['wt-session@windows-terminal']" ;;
    esac

    # Its own data folder: the login (credentials.ini) is there, not in the
    # user's home. Never on WSL's GPU, which it doesn't start on; it only
    # sends the shell's picture, which the shell drew. (Nor can it encode on
    # it: its hardware encoders, NVIDIA's included, need EGL on a GPU with a
    # DRM render node, which WSL's isn't.) Up to 4 frames may wait for
    # Windows to acknowledge them before it holds the next back, rather than
    # upstream's 2, which a connection within the same machine makes the
    # frame rate's limit (grd-frames-in-flight.patch; a server without the
    # patch ignores this). Started with the shell rather than after it: it
    # waits for the shell itself, and starts listening as soon as it's there.
    env -u LD_LIBRARY_PATH -u GALLIUM_DRIVER -u MESA_D3D12_DEFAULT_ADAPTER_NAME LIBGL_ALWAYS_SOFTWARE=1 \
        XDG_DATA_HOME="$rdp" /usr/libexec/gnome-remote-desktop-daemon --headless &
    server=$!

    # No monitor of its own: the Remote Desktop server adds one the size of
    # the window that connects, and resizes it with the window. On WSL's GPU
    # if startwm.sh found it working. If the shell can't start that way (it
    # exits, or isn't up in a minute and a half: a first start compiles its
    # shaders, which can be slow), on the CPU, now and for as long as WSL's
    # driver stays the same version (gpu-failed; see startwm.sh). Merely
    # being slow, while it's still running, isn't failing.
    gnome-shell --headless &
    shell=$!
    if [ "${GALLIUM_DRIVER:-}" = d3d12 ]; then
        if ! shell_started "$shell" 90; then
            kill "$shell" 2>/dev/null
            echo "Nexus Terminal: GNOME Shell didn't start on WSL's GPU; drawing on the CPU" >&2
            [ -z "${WT_GPU_KEY:-}" ] || printf '%s\n' "$WT_GPU_KEY" >"$XDG_CONFIG_HOME/gpu-failed"
            rm -f "$XDG_CONFIG_HOME/gpu-works"
            LIBGL_ALWAYS_SOFTWARE=1
            GALLIUM_DRIVER=llvmpipe
            export LIBGL_ALWAYS_SOFTWARE GALLIUM_DRIVER
            unset LD_LIBRARY_PATH
            gnome-shell --headless &
            shell=$!
            gdbus wait --session --timeout 60 org.gnome.Shell >/dev/null 2>&1
        fi
    else
        gdbus wait --session --timeout 30 org.gnome.Shell >/dev/null 2>&1
    fi

    # The distribution's own dock, colours and theme (wt-branding's), once;
    # the first time, when they've been fetched. Not if they can't be.
    (
        tries=0
        until wt_apply_branding; do
            [ ! -e "$wt_failed" ] || exit 0
            tries=$((tries + 1))
            [ "$tries" -lt 300 ] || exit 0
            sleep 3
        done
    ) </dev/null >/dev/null 2>&1 &

    for daemon in $settings_daemons; do
        if [ -x "/usr/libexec/gsd-$daemon" ]; then
            "/usr/libexec/gsd-$daemon" >/dev/null 2>&1 &
        fi
    done

    # The session lasts as long as the shell. Log Out ends the shell (the
    # wt-session extension answers it in gnome-session's place); the server
    # goes with it, which closes the connection, and with it the window in
    # Terminal. Left running, it would show a session with no shell, and the
    # next click of the monitor button would connect to that.
    wait "$shell"
    kill "$server" 2>/dev/null
}
