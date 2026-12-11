#!/bin/bash
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# Builds the desktops that Enhanced session brings with it, from Ubuntu 26.04,
# as layers that stack with overlayfs: base (sound, GL, shared libraries),
# apps on it (the applications every desktop has), gnome on apps and
# Ubuntu's look on gnome; xrdp on apps, and xfce and cinnamon on xrdp. GNOME is shown by its own Remote Desktop server; Xfce and
# Cinnamon, which have none, by xrdp. layers/*/parent says which layer each one goes on.
#
# Run as root on an x86_64 Debian or Ubuntu machine with debootstrap, gcc,
# libc6-dev, make, git, attr, curl, busybox-static, python3, libarchive-tools
# and zstd installed, and overlayfs in its kernel. Writes bundle/:
# busybox-x86_64, zstd-x86_64, each layer as <name>-x86_64.tar.zst.NN,
# layers.txt, which lists them, and the distributions' boot splashes
# (splash-<ID>.txt: Ubuntu's here, the others' by build-splashes.py). See
# README.md.
#
# Argument: a working folder, kept between runs so base needn't be
# bootstrapped again (default: a new temporary one).
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# Its inputs as Linux reads them: a checkout on Windows can give them Windows
# line endings, which break the scripts (set: pipefail: invalid option name)
# and the package lists. The bundle it writes is left alone.
find "$here" -path "$here/bundle" -prune -o -type f \( -name '*.sh' -o -name '*.patch' -o -name '*.list' \
    -o -name '*.c' -o -name packages -o -name parent -o -name patched \) -print0 |
    { xargs -0 -r grep -lZ $'\r$' || true; } | xargs -0 -r sed -i 's/\r$//'
work=${1:-$(mktemp -d)}
# Nexus Terminal: one build at a time in a work folder. Two at once took
# each other's mounts away (install_xrdp and build_patched clear their build
# folders as they start), and one died with "Terminated". A folder with the
# builder's pid rather than flock(1), whose lock the build's long-lived
# processes would inherit; one whose builder has gone is taken over.
mkdir -p "$work"
lock=$work/.build-lock
if ! mkdir "$lock" 2>/dev/null; then
    holder=$(cat "$lock/pid" 2>/dev/null || true)
    if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
        echo "error: another build (process $holder) is already running in $work; wait for it to finish" >&2
        exit 1
    fi
    rm -rf "$lock"
    mkdir "$lock"
fi
printf '%s\n' "$$" >"$lock/pid"
mirror=http://archive.ubuntu.com/ubuntu
suite=resolute
out=$here/bundle

# Bottom first: each one's parent comes before it.
layers=(base apps gnome ubuntu fedora el sle xrdp xfce cinnamon)

packages_of() {
    sed 's/#.*//' "$here/layers/$1/packages" | xargs
}

parent_of() {
    if [ -f "$here/layers/$1/parent" ]; then
        cat "$here/layers/$1/parent"
    fi
}

# Where a layer's files are: base is a plain folder, the others are what
# overlayfs wrote above the layers below them.
dir_of() {
    printf '%s\n' "$work/layers/$1"
}

# lowerdir= for building on top of a layer: it and everything under it.
lower_of() {
    local name=$1 lower=
    while [ -n "$name" ]; do
        lower=${lower:+$lower:}$(dir_of "$name")
        name=$(parent_of "$name")
    done
    printf '%s\n' "$lower"
}

mounted=()
cleanup() {
    local i
    for ((i = ${#mounted[@]} - 1; i >= 0; i--)); do
        umount "${mounted[i]}" 2>/dev/null || umount -l "${mounted[i]}" 2>/dev/null || true
    done
    mounted=()
}
trap 'cleanup; rm -rf "$lock"' EXIT

# Never with the terminal as its input: apt adjusts a terminal it's given,
# and when the build's output goes into a pipe (| tee) the terminal stops it
# for that (SIGTTOU), with no message, for good.
in_root() {
    local root=$1
    shift
    chroot "$root" env DEBIAN_FRONTEND=noninteractive "$@" </dev/null
}

sources_list() {
    cat <<SOURCES
deb $mirror $suite main universe
deb $mirror $suite-updates main universe
deb $mirror $suite-security main universe
SOURCES
}

# What every layer drops: what's of no use on a running desktop. The
# copyright files stay: they're the licences the packages ship under. Only
# what this layer added is affected (lower layers were trimmed already).
trim() {
    local root=$1
    find "$root/usr/share/doc" -type f ! -name copyright -delete 2>/dev/null || true
    rm -rf "$root"/usr/share/{man,info,lintian,linda,gtk-doc,bash-completion,zsh,locale,bug}
    # Help (yelp) in English only, like the rest.
    find "$root/usr/share/help" -mindepth 1 -maxdepth 1 ! -name C -exec rm -rf {} + 2>/dev/null || true
    rm -rf "$root"/usr/share/icons/*/{512x512,256x256,96x96,64x64,cursors.tmp}
    rm -rf "$root"/var/log/* "$root"/tmp/*
}

# The caches built from the files of every layer up to this one: as they
# depend on all of those, the top layer carries its own. Built after
# trimming, so nothing rescans them.
caches() {
    local root=$1 theme
    in_root "$root" ldconfig
    [ ! -d "$root/usr/share/glib-2.0/schemas" ] || in_root "$root" glib-compile-schemas /usr/share/glib-2.0/schemas
    [ ! -d "$root/usr/share/mime/packages" ] || in_root "$root" update-mime-database /usr/share/mime
    [ ! -d "$root/usr/share/applications" ] || in_root "$root" update-desktop-database -q /usr/share/applications
    [ ! -d "$root/etc/dconf/db" ] || in_root "$root" dconf update
    for theme in "$root"/usr/share/icons/*/; do
        [ -f "$theme/index.theme" ] && in_root "$root" gtk-update-icon-cache -f -q "/usr/share/icons/$(basename "$theme")"
    done
    local loaders=/usr/lib/x86_64-linux-gnu/gdk-pixbuf-2.0/gdk-pixbuf-query-loaders
    [ ! -x "$root$loaders" ] || in_root "$root" "$loaders" --update-cache
    in_root "$root" fc-cache -f
}

# Only in the files this layer added or changed: stripping the layers below
# would copy all of them up.
strip_layer() {
    local dir=$1
    find "$dir/usr/lib" -name '*.a' -delete 2>/dev/null || true
    find "$dir/usr/lib" -type f -name '*.so*' -exec strip --strip-unneeded {} + 2>/dev/null || true
}

# A folder overlayfs marked opaque (deleted, then made again) hides everything
# under it in the layers below. tar can't carry that mark, so it becomes one
# whiteout (a 0/0 character device, which can) for each thing it hid.
flatten_opaque() {
    local dir=$1 lower=$2 opaque relative below entry
    getfattr -R -h --absolute-names -m '^trusted\.overlay\.opaque$' -d "$dir" 2>/dev/null |
        sed -n 's/^# file: //p' |
        while IFS= read -r opaque; do
            relative=${opaque#"$dir"}
            IFS=: read -r -a below <<<"$lower"
            for lowerdir in "${below[@]}"; do
                [ -d "$lowerdir$relative" ] || continue
                for entry in "$lowerdir$relative"/* "$lowerdir$relative"/.[!.]* "$lowerdir$relative"/..?*; do
                    [ -e "$entry" ] || [ -L "$entry" ] || continue
                    entry=$opaque/${entry##*/}
                    [ -e "$entry" ] || [ -L "$entry" ] || mknod "$entry" c 0 0
                done
            done
            setfattr -x trusted.overlay.opaque "$opaque"
        done
}

build_base() {
    local root
    root=$(dir_of base)
    mkdir -p "$work/layers"

    # Every Ubuntu release bootstraps the same way: gutsy's script, for a
    # debootstrap too old to know this one.
    local script=/usr/share/debootstrap/scripts/$suite
    [ -e "$script" ] || script=/usr/share/debootstrap/scripts/gutsy
    [ -d "$root/usr" ] ||
        debootstrap --variant=minbase --components=main,universe "$suite" "$root" "$mirror" "$script"

    sources_list >"$root/etc/apt/sources.list"
    # No services start while packages install.
    printf '#!/bin/sh\nexit 101\n' >"$root/usr/sbin/policy-rc.d"
    chmod 755 "$root/usr/sbin/policy-rc.d"
    mount --bind /proc "$root/proc"
    mounted+=("$root/proc")
    in_root "$root" apt-get update -qq
    # shellcheck disable=SC2046
    in_root "$root" apt-get install -y -qq --no-install-recommends $(packages_of base)
    in_root "$root" apt-get clean
    cleanup
    rm -f "$root/usr/sbin/policy-rc.d"

    gcc -static -O2 -Wall -o "$root/usr/local/bin/wt-host" "$here/src/wt-host.c"
    chown root:root "$root/usr/local/bin/wt-host"
    chmod 4755 "$root/usr/local/bin/wt-host"

    # The session: startwm.sh up to its D-Bus, session.sh after, and each
    # desktop's layer adds /usr/share/wt-desktop/<name>.sh. namespace_setup
    # starts it as the user.
    install -d "$root/usr/share/wt-desktop"
    install -m 755 "$here/src/startwm.sh" "$root/usr/share/wt-desktop/startwm.sh"
    install -m 644 "$here/src/session.sh" "$root/usr/share/wt-desktop/session.sh"
    install -m 755 "$here/src/wt-wallpaper.sh" "$root/usr/local/bin/wt-wallpaper"
    install -m 755 "$here/src/wt-branding.sh" "$root/usr/local/bin/wt-branding"
    install -m 755 "$here/src/wt-mozilla.sh" "$root/usr/local/bin/wt-mozilla"
    # Firefox and Thunderbird, once wt-mozilla has fetched them, open web
    # pages and mail.
    {
        echo '[Default Applications]'
        printf '%s=org.mozilla.firefox.desktop\n' x-scheme-handler/http x-scheme-handler/https text/html application/xhtml+xml
        printf '%s=org.mozilla.thunderbird.desktop\n' x-scheme-handler/mailto message/rfc822
    } >"$root/etc/xdg/mimeapps.list"
    # Mounted over by namespace_setup: fetched applications.
    install -d "$root/opt/wt-apps"
    pin_wallpapers "$here/looks.list" >"$root/usr/share/wt-desktop/looks.list"
    chmod 644 "$root/usr/share/wt-desktop/looks.list"
    install -m 644 "$here/wallpapers.list" "$root/usr/share/wt-desktop/wallpapers.list"

    # The desktop's TLS certificate, made for each install when it's first
    # started (namespace_setup), for GNOME's Remote Desktop server.
    install -d -m 755 "$root/etc/wt-desktop"

    # The system bus runs as root: the runtime has the distribution's passwd,
    # which has no messagebus user.
    sed -i '/<user>messagebus<\/user>/d' "$root/usr/share/dbus-1/system.conf"

    # The GPU check at session start needs this; the name only exists with a
    # wrapper package that the runtime doesn't have.
    ln -sf glxinfo.x86_64-linux-gnu "$root/usr/bin/glxinfo"

    # WSL's GPU libraries, which come from Windows and live in the distribution.
    ln -sfn /host/usr/lib/wsl "$root/usr/lib/wsl"

    # Mounted over by namespace_setup: the wallpapers fetched so far.
    install -d "$root/usr/share/backgrounds/wt"

    # Generated for each install when it's unpacked: never shipped.
    rm -f "$root"/etc/ssl/private/ssl-cert-snakeoil.key "$root"/etc/ssl/certs/ssl-cert-snakeoil.pem
    rm -rf "$root"/var/cache/apt/* "$root"/var/cache/debconf/*-old
    : >"$root/etc/machine-id"

    trim "$root"
    strip_layer "$root"
    caches "$root"
}

# looks.list, with a hash for each wallpaper URL that has "-" for one; or "-"
# for the URL, so that it's never fetched, if it couldn't be reached. The
# image is only hashed: never kept.
pin_wallpapers() {
    local id scheme colour url sha file
    file=$(mktemp)
    while IFS= read -r line; do
        case $line in
        '#'* | '')
            printf '%s\n' "$line"
            continue
            ;;
        esac
        read -r id scheme colour url sha <<<"$line"
        if [ "${url:--}" != - ] && [ "${sha:--}" = - ]; then
            if curl -fsSL --proto =https --max-time 300 -o "$file" "$url"; then
                sha=$(sha256sum "$file" | cut -c1-64)
                echo "pinned $id's wallpaper: $sha" >&2
            else
                echo "warning: couldn't fetch $id's wallpaper; it won't have one" >&2
                url=-
            fi
        fi
        printf '%-12s %-7s %-8s %s %s\n' "$id" "$scheme" "$colour" "${url:--}" "${sha:--}"
    done <"$1"
    rm -f "$file"
}

# Rebuilds the source package $1 of what's installed in root $2 (a layer's
# merged view), the same version, with patches $4... (from src/) applied, and
# installs its binary packages that are installed there over them. Built in a
# throwaway overlay on lowerdir $3 (the layers below), so its compilers and
# build dependencies never reach a layer.
build_patched() {
    local source=$1 root=$2 lower=$3 build version debs deb package patch
    shift 3
    # shellcheck disable=SC2016 # dpkg's format, not the shell's
    version=$(in_root "$root" dpkg-query -W -f '${source:Package} ${source:Version}\n' |
        awk -v s="$source" '$1 == s { print $2; exit }')
    [ -n "$version" ] || {
        echo "error: $source isn't installed in this layer, so it can't be patched" >&2
        return 1
    }
    build=$work/patched/$source
    umount -R -l "$build/root" 2>/dev/null || true
    rm -rf "$build"
    mkdir -p "$build/upper" "$build/work" "$build/root" "$build/out"
    mount -t overlay overlay \
        -o "lowerdir=$lower,upperdir=$build/upper,workdir=$build/work,redirect_dir=off,metacopy=off,index=off,xino=off" \
        "$build/root"
    mounted+=("$build/root")
    mount --bind /proc "$build/root/proc"
    mounted+=("$build/root/proc")

    printf '#!/bin/sh\nexit 101\n' >"$build/root/usr/sbin/policy-rc.d"
    chmod 755 "$build/root/usr/sbin/policy-rc.d"
    sources_list | sed 's/^deb /deb-src /' >"$build/root/etc/apt/sources.list.d/wt-source.list"
    in_root "$build/root" apt-get update -qq
    in_root "$build/root" apt-get build-dep -y -qq "$source=$version"
    mkdir -p "$build/root/tmp/build"
    in_root "$build/root" sh -c "cd /tmp/build && apt-get source -qq '$source=$version'"
    local tree
    tree=$(find "$build/root/tmp/build" -mindepth 1 -maxdepth 1 -type d | head -n 1)
    for patch in "$@"; do
        echo "patching $source with $patch" >&2
        patch -d "$tree" -p1 --forward <"$here/src/$patch"
    done
    in_root "$build/root" sh -c "cd /tmp/build/${tree##*/} &&
        DEB_BUILD_OPTIONS='nocheck noddebs parallel=$(nproc)' dpkg-buildpackage -b -uc -us >/tmp/build/log 2>&1" || {
        tail -n 40 "$build/root/tmp/build/log" >&2
        echo "error: building the patched $source failed (full log: $build/root/tmp/build/log)" >&2
        return 1
    }
    cp "$build/root/tmp/build/"*.deb "$build/out/"

    # Only the binary packages the layer has: the source makes others.
    debs=()
    for deb in "$build/out/"*.deb; do
        package=$(dpkg-deb -f "$deb" Package)
        # shellcheck disable=SC2016 # dpkg's format, not the shell's
        if in_root "$root" dpkg-query -W -f '${Status}' "$package" 2>/dev/null | grep -q 'install ok installed'; then
            cp "$deb" "$root/tmp/"
            debs+=("/tmp/${deb##*/}")
        fi
    done
    in_root "$root" dpkg -i "${debs[@]}"
    rm -f "$root"/tmp/*.deb

    umount "$build/root/proc" "$build/root"
    mounted=("${mounted[@]:0:${#mounted[@]}-2}")
    rm -rf "$build"
}

# xrdp and xorgxrdp, upstream's (newer than Ubuntu's, and patched: see
# src/xrdp-*.patch), for the xrdp layer, whose merged root is $1: built in a
# throwaway overlay over it, so that compilers and headers never reach a
# layer, then installed into it with the libraries they're linked against
# and their settings. Xorg and xauth come from the layer's packages.
xrdp_tag=v0.10.6.1
xorgxrdp_tag=v0.10.5
install_xrdp() {
    local root=$1 build=$work/xrdp-build
    umount -R -l "$build/root" 2>/dev/null || true
    rm -rf "$build"
    mkdir -p "$build/upper" "$build/work" "$build/root"
    mount -t overlay overlay \
        -o "lowerdir=$root,upperdir=$build/upper,workdir=$build/work,redirect_dir=off,metacopy=off,index=off,xino=off" \
        "$build/root"
    mounted+=("$build/root")
    mount --bind /proc "$build/root/proc"
    mounted+=("$build/root/proc")

    mkdir -p "$build/root/n"
    git clone -q --depth 1 --branch "$xrdp_tag" --recurse-submodules --shallow-submodules \
        https://github.com/neutrinolabs/xrdp "$build/root/n/xrdp"
    git clone -q --depth 1 --branch "$xorgxrdp_tag" https://github.com/neutrinolabs/xorgxrdp "$build/root/n/xorgxrdp"
    local patch
    for patch in "$here"/src/xrdp-*.patch; do
        echo "patching xrdp with ${patch##*/}" >&2
        patch -d "$build/root/n/xrdp" -p1 --forward <"$patch"
    done

    printf '#!/bin/sh\nexit 101\n' >"$build/root/usr/sbin/policy-rc.d"
    chmod 755 "$build/root/usr/sbin/policy-rc.d"
    in_root "$build/root" apt-get update -qq
    in_root "$build/root" apt-get install -y -qq --no-install-recommends gcc g++ make autoconf automake libtool \
        nasm pkg-config libssl-dev libpam0g-dev libx11-dev libxfixes-dev libxrandr-dev libjpeg-dev \
        libturbojpeg0-dev libfuse3-dev libopus-dev libmp3lame-dev libpixman-1-dev libx264-dev libfreetype-dev \
        xserver-xorg-dev x11proto-dev libepoxy-dev libgbm-dev
    in_root "$build/root" sh -ec '
        cd /n/xrdp
        ./bootstrap >/dev/null
        ./configure -q --prefix=/usr --sysconfdir=/etc --localstatedir=/var --libdir=/usr/lib/x86_64-linux-gnu \
            --enable-fuse --enable-pixman --enable-x264 --enable-jpeg --enable-tjpeg --enable-opus --enable-mp3lame \
            --enable-vsock
        make -s -j"$(nproc)" >/dev/null
        make -s install DESTDIR=/n/out >/dev/null
        cd /n/xorgxrdp
        ./bootstrap >/dev/null
        XRDP_CFLAGS=-I/n/xrdp/common ./configure -q --prefix=/usr --libdir=/usr/lib
        make -s -j"$(nproc)" >/dev/null
        make -s install DESTDIR=/n/out >/dev/null
    '
    # The packages of the libraries they're linked against (not the -dev
    # ones: what those depend on), for the layer itself.
    local libraries
    # shellcheck disable=SC2016 # for the build root's shell
    libraries=$(in_root "$build/root" sh -c '
        find /n/out -type f \( -perm -u+x -o -name "*.so*" \) |
            LD_LIBRARY_PATH=/n/out/usr/lib/x86_64-linux-gnu:/n/out/usr/lib/x86_64-linux-gnu/xrdp xargs -r ldd 2>/dev/null |
            awk "\$2 == \"=>\" && \$3 ~ /^\\// && \$3 !~ /^\\/n\\// { print \$3 }" | sort -u |
            while read -r library; do dpkg -S "$(readlink -f "$library")" 2>/dev/null || dpkg -S "$library" 2>/dev/null; done |
            cut -d: -f1 | sort -u')
    umount "$build/root/proc" "$build/root"
    mounted=("${mounted[@]:0:${#mounted[@]}-2}")

    # What was built is in the throwaway overlay's upper folder, now that it's
    # unmounted.
    local built=$build/upper/n/out
    rm -f "$built"/etc/pam.d/xrdp-sesman "$built"/etc/xrdp/{key.pem,cert.pem,rsakeys.ini}
    find "$built" \( -name '*.a' -o -name '*.la' \) -delete
    rm -rf "$built"/usr/include "$built"/usr/lib/x86_64-linux-gnu/pkgconfig "$built"/usr/lib/pkgconfig \
        "$built"/etc/init.d "$built"/usr/lib/systemd "$built"/etc/default
    cp -a "$build/upper/n/out/." "$root/"
    rm -rf "$build"

    # shellcheck disable=SC2086 # one package each
    [ -z "$libraries" ] || in_root "$root" apt-get install -y -qq --no-install-recommends $libraries

    local sesman=$root/etc/xrdp/sesman.ini ini=$root/etc/xrdp/xrdp.ini
    # xrdp: runs as root (the runtime has the distribution's passwd, which has
    # no xrdp user), only the Xorg session, logged straight into: the login
    # Terminal sends (RDP_LOGON_AUTO, its user and the one-time secret) is
    # checked by wt-auth, with no login screen, progress window or teal
    # backdrop. Its port is given as it starts (start_xrdp in
    # WslEnhancedSession.cpp).
    sed -i -e 's/^runtime_user=/#runtime_user=/' -e 's/^runtime_group=/#runtime_group=/' \
        -e 's/^#\?autorun=.*/autorun=Xorg/' -e 's/^#\?hidelogwindow=.*/hidelogwindow=true/' \
        -e 's/^ls_top_window_bg_color=.*/ls_top_window_bg_color=000000/' "$ini"
    sed -i -e '/^\[Xvnc\]/,$d' "$ini"
    grep -q '^hidelogwindow=true' "$ini" || sed -i '/^\[Globals\]/a hidelogwindow=true' "$ini"
    # The desktop's certificate, made for each install as it first starts
    # (namespace_setup), as GNOME's server has it.
    ln -sf /etc/wt-desktop/cert.pem "$root/etc/xrdp/cert.pem"
    ln -sf /etc/wt-desktop/key.pem "$root/etc/xrdp/key.pem"

    # xrdp-sesman: the session is the bundled desktop's (startwm.sh, in base),
    # never the user's own; no ~/thinclient_drives (Windows' drives are there
    # already, through WSL); and a display number of the distribution's own,
    # past the default limit (X11DisplayOffset, set as it starts: X's
    # abstract sockets are in the network namespace every WSL distribution
    # shares).
    sed -i -e 's/^#\?MaxDisplayNumber=.*/MaxDisplayNumber=2000/' \
        -e 's/^#\?EnableFuseMount=.*/EnableFuseMount=false/' \
        -e 's/^#\?EnableUserWindowManager=.*/EnableUserWindowManager=false/' "$sesman"
    grep -q '^EnableFuseMount=' "$sesman" || sed -i '/^\[Chansrv\]/a EnableFuseMount=false' "$sesman"
    grep -q '^MaxDisplayNumber=' "$sesman" || sed -i '/^\[Sessions\]/a MaxDisplayNumber=2000' "$sesman"
    # Xorg itself, not the wrapper that would want a console for it.
    sed -i 's|^param=Xorg$|param=/usr/lib/xorg/Xorg|' "$sesman"
    ln -sf /usr/share/wt-desktop/startwm.sh "$root/etc/xrdp/startwm.sh"

    # The one-time secret, and nothing else, logs in.
    install -m 755 "$here/src/wt-auth.sh" "$root/usr/local/bin/wt-auth"

    # The wallpaper of the desktops xrdp shows (see x11-wallpaper.sh).
    install -D -m 644 "$here/src/x11-wallpaper.sh" "$root/usr/share/wt-desktop/x11-wallpaper.sh"
    cat >"$root/etc/pam.d/xrdp-sesman" <<'PAM'
# Nexus Terminal: only the desktop's one-time secret (wt-auth). pam_permit
# for the session's credentials, which pam_exec doesn't set.
auth     required   pam_exec.so quiet expose_authtok /usr/local/bin/wt-auth
auth     required   pam_permit.so
account  required   pam_permit.so
session  required   pam_permit.so
password required   pam_deny.so
PAM

    # The picture: H.264 first, at 60 frames a second, encoded for the least
    # delay (ultrafast, zerolatency, no bitrate cap on a LAN: xrdp's own
    # defaults), on two threads, which x264's zero-latency mode splits each
    # frame across, so a large frame takes about half as long.
    sed -i 's/^threads *= *1 /threads = 2 /' "$root/etc/xrdp/gfx.toml"
    grep -q '^threads = 2' "$root/etc/xrdp/gfx.toml" || echo "warning: x264's threads not set in gfx.toml" >&2

    # Software GL for the X server; never the GPU route (there's no GPU behind
    # an RDP display, and WSL's render node isn't a normal one).
    sed -i -e 's|Option "DRMDevice".*|Option "DRMDevice" ""|' -e 's|Option "DRI3".*|Option "DRI3" "0"|' \
        "$root/etc/X11/xrdp/xorg.conf"
}

# Builds a layer on top of its parent: installs its packages and runs its
# setup.sh in the merged view; what overlayfs writes above is the layer.
# layers/<name>/patched lists source packages rebuilt with patches, one per
# line: the source package, then the patches (from src/).
build_layer() {
    local name=$1 parent dir lower merged scratch
    parent=$(parent_of "$name")
    dir=$(dir_of "$name")
    lower=$(lower_of "$parent")
    merged=$work/merged/$name
    scratch=$work/scratch/$name

    # A run that was killed can leave its mounts behind, which the folders
    # can't be deleted under.
    umount -R -l "$merged" 2>/dev/null || true
    rm -rf "$dir" "$scratch" "$merged"
    mkdir -p "$dir" "$scratch" "$merged"
    # Plain overlayfs, nothing that needs its own extended attributes to read
    # back: a renamed folder is copied, and metadata changes copy the file.
    mount -t overlay overlay \
        -o "lowerdir=$lower,upperdir=$dir,workdir=$scratch,redirect_dir=off,metacopy=off,index=off,xino=off" \
        "$merged"
    mounted+=("$merged")
    mount --bind /proc "$merged/proc"
    mounted+=("$merged/proc")

    printf '#!/bin/sh\nexit 101\n' >"$merged/usr/sbin/policy-rc.d"
    chmod 755 "$merged/usr/sbin/policy-rc.d"
    in_root "$merged" apt-get update -qq
    # shellcheck disable=SC2046
    in_root "$merged" apt-get install -y -qq --no-install-recommends $(packages_of "$name")
    if [ -f "$here/layers/$name/patched" ]; then
        local line words
        while IFS= read -r line; do
            read -r -a words <<<"${line%%#*}"
            [ "${#words[@]}" -eq 0 ] || build_patched "${words[0]}" "$merged" "$lower" "${words[@]:1}"
        done <"$here/layers/$name/patched"
    fi
    if [ "$name" = xrdp ]; then
        install_xrdp "$merged"
    fi
    in_root "$merged" apt-get clean
    rm -f "$merged/usr/sbin/policy-rc.d"

    if [ -f "$here/layers/$name/setup.sh" ]; then
        # WT_KALI_SOURCES: where xfce's setup.sh keeps the source of Kali's
        # theme, which collect-sources.sh publishes (Kali's archive keeps
        # only its latest, so it's kept as it's taken).
        WT_KALI_SOURCES=$work/sources/kali bash ${BASH_XTRACEFD:+-x} "$here/layers/$name/setup.sh" "$merged"
    fi
    if [ -f "$here/layers/$name/session.sh" ]; then
        install -m 644 "$here/layers/$name/session.sh" "$merged/usr/share/wt-desktop/$name.sh"
    fi

    trim "$merged"
    caches "$merged"
    cleanup

    strip_layer "$dir"
    flatten_opaque "$dir" "$lower"
    rm -rf "$scratch" "$merged"
}

# Not shipped in any layer: package management and compilers' leftovers;
# and Python, except in a layer whose applications run it (a file named
# python in its folder: the apps layer's Showtime, and Cinnamon's launcher,
# settings and screensaver). Kept in the build so that each layer can still
# install on top of the last; a layer above one that ships Python has it.
excludes=(
    --exclude=./usr/bin/apt --exclude='./usr/bin/apt-*' --exclude=./usr/lib/apt --exclude=./var/lib/apt
    --exclude=./etc/apt --exclude=./var/cache/apt --exclude=./var/cache/debconf --exclude=./var/lib/dpkg
    --exclude=./usr/include --exclude=./usr/lib/gcc
)
python_excludes=(--exclude='./usr/lib/python3*' --exclude='./usr/bin/python3*')

# zstd, static, for the distribution: it unpacks the layers about ten times
# as fast as BusyBox's xz (seconds rather than half a minute on first use),
# for files under a tenth bigger.
build_zstd() {
    local source=$work/zstd
    rm -rf "$source"
    git clone -q --depth 1 --branch v1.5.7 https://github.com/facebook/zstd "$source"
    make -s -C "$source/programs" zstd-release MOREFLAGS="-static -O2" -j"$(nproc)" >/dev/null
    strip "$source/programs/zstd"
    zstd=$source/programs/zstd
}

# Writes a layer as bundle/<name>-x86_64.tar.zst.NN, split so that no file is
# over GitHub's limit (Terminal sends them in order), and prints its version:
# its own hash with its parent's, so that a new base makes new desktops.
# --long=27 must match the unpacking in WslEnhancedSession.cpp.
package_layer() {
    local name=$1 parent_version=$2 dir
    dir=$(dir_of "$name")
    rm -f "$out/$name-x86_64.tar.zst."*
    local leave=("${excludes[@]}")
    [ -e "$here/layers/$name/python" ] || leave+=("${python_excludes[@]}")
    # Real timestamps: the icon and font caches are only trusted against them.
    tar -C "$dir" --numeric-owner --sort=name "${leave[@]}" -cf - . | "$zstd" -q -19 --long=27 -T0 |
        split -b 95M -d -a 2 - "$out/$name-x86_64.tar.zst."
    { cat "$out/$name-x86_64.tar.zst."*; printf '%s' "$parent_version"; } | sha256sum | cut -c1-16
}

# Ubuntu's boot splash, for Terminal to show while an Ubuntu distribution
# without Plymouth of its own (as WSL's are) starts its desktop: the default
# theme's (bgrt, without a firmware logo: Ubuntu's emblem) from
# plymouth-theme-spinner, and the wordmark it links to. Written as the lines
# the helper's probe prints (see splash in WslEnhancedSession.cpp). The
# package is only fetched and unpacked here, never installed in a layer.
build_splash() {
    local base deb theme spinner wordmark frames count tmp_time
    base=$(dir_of base)
    # The base layer's /tmp as it was, after: its time is in the layer's
    # tar, and a new one each run made base (and every layer above it, whose
    # version includes its parent's) a new version, uploaded again, though
    # nothing in it had changed.
    tmp_time=$(stat -c %y "$base/tmp")
    rm -rf "$base/tmp/splash"
    mkdir -p "$base/tmp/splash"
    (cd "$base/tmp/splash" && chroot "$base" sh -c 'cd /tmp/splash && apt-get download -qq plymouth-theme-spinner' </dev/null)
    deb=$(ls "$base"/tmp/splash/plymouth-theme-spinner_*.deb)
    dpkg-deb -x "$deb" "$work/splash"
    theme=$work/splash/usr/share/plymouth/themes/bgrt/bgrt.plymouth
    spinner=$work/splash/usr/share/plymouth/themes/spinner
    wordmark=$(dir_of base)/usr/share/pixmaps/ubuntu-logo-text-dark.png
    [ -f "$theme" ] && [ -f "$spinner/bgrt-fallback.png" ] && [ -f "$wordmark" ] || {
        echo "warning: no Ubuntu boot splash: plymouth-theme-spinner isn't as expected" >&2
        rm -rf "$base/tmp/splash" "$work/splash"
        touch -d "$tmp_time" "$base/tmp"
        return 0
    }
    frames=$(ls "$spinner"/throbber-[0-9]*.png)
    count=$(printf '%s\n' "$frames" | wc -l)
    {
        echo "# Ubuntu's boot splash ($(basename "$deb" .deb)), as the helper's probe prints"
        echo "# it; written by build-runtime.sh. See splash in WslEnhancedSession.cpp."
        echo "splash-colour=000000"
        echo "splash-emblem=$(base64 -w0 "$spinner/bgrt-fallback.png")"
        echo "splash-image=0.5 0.96 $(base64 -w0 "$wordmark")"
        echo "splash-spinner=0.5 0.7 $((2000 / count))"
        for frame in $frames; do
            echo "splash-frame=$(base64 -w0 "$frame")"
        done
    } >"$out/splash-ubuntu.txt"
    rm -rf "$base/tmp/splash" "$work/splash"
    touch -d "$tmp_time" "$base/tmp"
}

# A layer built by an earlier run is kept (its .done marks it whole), and so
# are the ones above it, unless a layer below was rebuilt. REBUILD=1 starts
# over.
rebuilt=
for name in "${layers[@]}"; do
    parent=$(parent_of "$name")
    if [ -z "${REBUILD:-}" ] && [ -f "$work/layers/$name.done" ] &&
        { [ -z "$parent" ] || [ "$work/layers/$name.done" -nt "$work/layers/$parent.done" ]; }; then
        echo "keeping the $name layer from an earlier build" >&2
        continue
    fi
    rm -f "$work/layers/$name.done"
    if [ "$name" = base ]; then
        build_base
    else
        build_layer "$name"
    fi
    touch "$work/layers/$name.done"
    rebuilt="$rebuilt $name"
done

# Set this to stop here and package separately (compressing takes minutes).
[ -z "${STOP_BEFORE_PACKAGE:-}" ] || exit 0

build_zstd
rm -rf "$out"
mkdir -p "$out"
declare -A versions=()
{
    echo "# name version parts; written by build-runtime.sh"
    for name in "${layers[@]}"; do
        parent=$(parent_of "$name")
        versions[$name]=$(package_layer "$name" "${parent:+${versions[$parent]}}")
        printf '%s %s %s\n' "$name" "${versions[$name]}" "$(find "$out" -name "$name-x86_64.tar.zst.*" | wc -l)"
    done
} >"$out/layers.txt.part"
mv "$out/layers.txt.part" "$out/layers.txt"
cp "$(command -v busybox)" "$out/busybox-x86_64"
build_splash
# The other distributions' boot splashes, each from its own packages; one
# whose repository can't be reached is skipped, with a warning, and shows its
# logo or Terminal's spinner instead. Can be run by itself to refresh them.
python3 "$here/build-splashes.py" "$out" || echo "warning: no boot splashes for the other distributions" >&2
cp "$zstd" "$out/zstd-x86_64"
cat "$out/layers.txt"
du -sh "$work"/layers/* "$out"/*
