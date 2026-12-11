#!/bin/sh
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# The bundled desktop's session, up to its own D-Bus; session.sh does the rest.
# namespace_setup in WslEnhancedSession.cpp runs it as the user. GNOME is
# Wayland only, and its own Remote Desktop server shows it.
# Its programs are the runtime's own; those of the user's distribution are
# reached through wt-host (see wt-host.c).

# Which of the bundled desktops this is (gnome or ubuntu), and the
# distribution's look (looks.list). Written by namespace_setup in
# WslEnhancedSession.cpp.
DESKTOP=gnome LOOK=other
# shellcheck disable=SC1091
[ -r /run/wt-desktop ] && . /run/wt-desktop
export DESKTOP LOOK

# In /tmp because that's shared with the distribution, whose programs need
# this too (for sound and the session bus).
XDG_RUNTIME_DIR=/tmp/.wt-enhanced-session-$(id -u)
export XDG_RUNTIME_DIR
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

# The distribution's applications, in this desktop's menu.
share=$XDG_RUNTIME_DIR/share
rm -rf "$share"
mkdir -p "$share/applications"
for dir in /host/usr/share /host/usr/local/share; do
    for entry in "$dir"/applications/*.desktop; do
        [ -e "$entry" ] || continue
        sed -e 's/^Exec=/Exec=wt-host /' -e '/^TryExec=/d' -e '/^DBusActivatable=/d' \
            "$entry" >"$share/applications/wt-host-${entry##*/}"
    done
done
ln -s /host/usr/share/icons "$share/icons"
ln -s /host/usr/share/pixmaps "$share/pixmaps"

XDG_DATA_DIRS=/opt/wt-apps/share:/usr/share/backgrounds/wt/share:/usr/local/share:/usr/share:$share
XDG_SESSION_TYPE=wayland
# Its own settings, so this desktop's look doesn't depend on, or change, a
# desktop the user may have in the distribution. And each kind of desktop its
# own: GNOME and Cinnamon both keep their look in org.gnome.desktop.interface
# (Cinnamon writes its theme there too), and Cinnamon's Mint-Y-Yaru, which
# GNOME doesn't have, left GNOME on its bare fallback theme and icons. GNOME
# (each of its looks) keeps the first folder, which also has the GPU
# settings below.
settings=$HOME/.config/windows-terminal-desktop
case $DESKTOP in
xfce | cinnamon) XDG_CONFIG_HOME=$settings-$DESKTOP ;;
*) XDG_CONFIG_HOME=$settings ;;
esac
# Software rendering, unless WSL's GPU works (below).
LIBGL_ALWAYS_SOFTWARE=1
GALLIUM_DRIVER=llvmpipe
export XDG_DATA_DIRS XDG_SESSION_TYPE XDG_CONFIG_HOME LIBGL_ALWAYS_SOFTWARE GALLIUM_DRIVER
mkdir -p "$XDG_CONFIG_HOME" "$settings"

# GNOME's terminals refuse anything but a UTF-8 locale, and C.UTF-8 is the
# one the runtime always has.
LANG=C.UTF-8
export LANG

# Sound, which systemd's user session would start on a normal desktop.
pipewire >/dev/null 2>&1 &
wireplumber >/dev/null 2>&1 &
pipewire-pulse >/dev/null 2>&1 &

cd "$HOME" || cd /

# Drawn on the CPU unless ~/.config/windows-terminal-desktop/gpu-rendering
# exists. On WSL's GPU (Mesa's DirectX driver, as WSLg's applications use)
# each frame is drawn faster, but then has to be read back off the GPU for
# the Remote Desktop server to send, through WSL's translation to DirectX,
# and for a desktop, which is mostly simple 2D work, that costs more than it
# saves: on the CPU it's drawn straight into memory, and felt smoother.
#
# With gpu-rendering (in $settings, for every desktop), on the GPU where WSL offers one: the applications, and
# GNOME Shell too (see layers/gnome/session.sh, which falls back if it
# can't). Tried out first with eglinfo, which needs no display: anything
# short of a real GPU stays on software rendering. A success is remembered
# until WSL's driver changes, as the check costs a second or more of every
# start; so is GNOME Shell failing to start on it (gpu-failed, written by
# layers/gnome/session.sh), so that a driver update tries the GPU again
# rather than the desktop staying on the CPU for good. Which it is goes in
# the session's log (stacks/*/state/session.log), as "Nexus Terminal:
# drawing on ...".
wsl_gpu_works() {
    if [ ! -e "$settings/gpu-rendering" ]; then
        echo "Nexus Terminal: drawing on the CPU (create $settings/gpu-rendering for the GPU)" >&2
        return 1
    fi
    if [ ! -e /dev/dxg ] || [ ! -e /usr/lib/wsl/lib/libd3d12.so ]; then
        echo "Nexus Terminal: drawing on the CPU: WSL offers no GPU (no /dev/dxg or libd3d12.so)" >&2
        return 1
    fi
    gpu_key=$(stat -Lc '%s %Y' /usr/lib/wsl/lib/libd3d12.so /usr/lib/wsl/lib/libdxcore.so 2>/dev/null | tr '\n' ' ')
    WT_GPU_KEY=$gpu_key
    export WT_GPU_KEY
    if [ -n "$gpu_key" ] && [ "$(cat "$settings/gpu-failed" 2>/dev/null)" = "$gpu_key" ]; then
        echo "Nexus Terminal: drawing on the CPU: GNOME Shell didn't start on this version of WSL's GPU driver" >&2
        return 1
    fi
    gpu_cache=$settings/gpu-works
    if [ -n "$gpu_key" ] && [ "$(sed -n 1p "$gpu_cache" 2>/dev/null)" = "$gpu_key" ]; then
        renderer=$(sed -n 2p "$gpu_cache" 2>/dev/null)
        echo "Nexus Terminal: drawing on WSL's GPU: ${renderer:-D3D12}" >&2
        return 0
    fi
    rm -f "$gpu_cache"
    renderer=$(env -u LIBGL_ALWAYS_SOFTWARE GALLIUM_DRIVER=d3d12 LD_LIBRARY_PATH=/usr/lib/wsl/lib EGL_PLATFORM=surfaceless \
        timeout 15 eglinfo.x86_64-linux-gnu -B -p surfaceless 2>/dev/null |
        grep -i 'renderer.*d3d12' | grep -vi 'basic render' | sed -n '1s/^[^:]*: *//p')
    if [ -z "$renderer" ]; then
        echo "Nexus Terminal: drawing on the CPU: Mesa's DirectX driver found no GPU (or only Microsoft's Basic Render Driver)" >&2
        return 1
    fi
    mkdir -p "$settings" && printf '%s\n%s\n' "$gpu_key" "$renderer" >"$gpu_cache"
    echo "Nexus Terminal: drawing on WSL's GPU: $renderer" >&2
    return 0
}

if wsl_gpu_works; then
    unset LIBGL_ALWAYS_SOFTWARE
    GALLIUM_DRIVER=d3d12
    LD_LIBRARY_PATH=/usr/lib/wsl/lib
    export GALLIUM_DRIVER LD_LIBRARY_PATH
fi

exec dbus-run-session -- /bin/sh /usr/share/wt-desktop/session.sh
