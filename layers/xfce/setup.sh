#!/bin/bash
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# Xfce: no screen locking or power management (there's no screen to lock or
# power to manage behind a Remote Desktop window), compositing off (every
# frame is sent as it's drawn), and Kali's look (below) without asking.
# Argument: the layer's root, mounted over the layers below it.
set -euo pipefail
root=$1
here=$(cd "$(dirname "$0")/../.." && pwd)

settings=$root/etc/xdg/xfce4/xfconf/xfce-perchannel-xml
mkdir -p "$settings"

# xfwm4's defaults, with the compositor off.
[ ! -f "$root/usr/share/xfwm4/defaults" ] ||
    sed -i 's/^use_compositing=.*/use_compositing=false/' "$root/usr/share/xfwm4/defaults"

# No "use default config / one empty panel" question at first start: Kali's
# panel (below) is there already.

# The package's session settings (its failsafe session, which is the one
# that starts), with nothing to lock, no power to manage and no session
# saving (a desktop that comes back with windows of programs from the last
# one would start them before Terminal has shown it).
session=$settings/xfce4-session.xml
sed -i '/<property name="FailsafeSessionName"/a\
    <property name="SaveOnExit" type="bool" value="false"/>' "$session"
sed -i 's|</channel>|  <property name="shutdown" type="empty">\
    <property name="LockScreen" type="bool" value="false"/>\
    <property name="ShowSuspend" type="bool" value="false"/>\
    <property name="ShowHibernate" type="bool" value="false"/>\
    <property name="ShowHybridSleep" type="bool" value="false"/>\
    <property name="ShowSwitchUser" type="bool" value="false"/>\
  </property>\
</channel>|' "$session"

# Terminals open in the user's distribution, not in this runtime (which has
# no apt, and none of their programs): Xfce's Terminal runs wt-host instead
# of the shell, as GNOME's Ptyxis does.
cat >"$settings/xfce4-terminal.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>

<channel name="xfce4-terminal" version="1.0">
  <property name="run-custom-command" type="bool" value="true"/>
  <property name="custom-command" type="string" value="/usr/local/bin/wt-host"/>
</channel>
XML

# ── Kali's look, for every distribution ─────────────────────────────────────
# Kali-Dark (its window and application theme) and Flat-Remix-Blue-Dark (its
# icons), with their orange versions (Kali-Orange-Dark, Flat-Remix-Orange-Dark:
# Flat-Remix's orange, #fd7d00) for Ubuntu; session.sh's apply_look picks.
# From Kali's own package of them, kali-themes-common (GPL-3.0+, its
# copyright file shipped with them): the only place Kali-Dark is published.
# Its logos and wallpapers aren't taken; Kali's own desktop gets those from
# Kali (wt-branding).
#
# Kali's archive is checked as apt would: its InRelease must be signed by
# Kali's archive key (the 2025 one, pinned here by fingerprint: the keyring
# downloaded beside it is only where gpgv finds it), the package index must
# have the hash InRelease gives, and the package the hash the index gives.
kali_archive=https://http.kali.org/kali
kali_keyring=https://archive.kali.org/archive-keyring.gpg
kali_key=827C8569F2518CC677FECA1AED65462EC8D5E4C5
kali=$(mktemp -d)
trap 'rm -rf "$kali"' EXIT

# The SHA-256 that file list $1 (Release's, or a package index) gives path
# or package $2 ("Filename" field), or nothing.
kali_hash_in_release() {
    awk -v path="$2" '/^SHA256:/ { inside = 1; next } /^[^ ]/ { inside = 0 } inside && $3 == path { print $1; exit }' "$1"
}
kali_fetch() {
    curl -fsSL --retry 3 -o "$2" "$1" || { echo "couldn't download $1" >&2; exit 1; }
}
# Nexus Terminal: http.kali.org sends each request to a mirror of its
# choosing, and two mirrors can be at different points of a sync: InRelease
# from one and Packages.gz from another didn't match. So InRelease is fetched
# first, and everything after it from the mirror that served it (printed
# here: the URL it was redirected to, less dists/kali-rolling/InRelease).
kali_mirror() {
    local url
    url=$(curl -fsSL --retry 3 -o "$2" -w '%{url_effective}' "$1") || { echo "couldn't download $1" >&2; exit 1; }
    case $url in
    */dists/kali-rolling/InRelease) printf '%s\n' "${url%/dists/kali-rolling/InRelease}" ;;
    *) printf '%s\n' "$kali_archive" ;;
    esac
}
kali_check() {
    [ -n "$2" ] && [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$2" ] ||
        { echo "${1##*/} from Kali's archive isn't the file its signed index names" >&2; exit 1; }
}

python3 -c 'import PIL' 2>/dev/null || { echo "the build machine has no Python imaging (python3-pil), which recolours Kali's look: build-desktops.ps1 installs it" >&2; exit 1; }
for tool in gpgv gzip dpkg-deb; do
    command -v "$tool" >/dev/null || { echo "the build machine has no $tool, which checks Kali's look: build-desktops.ps1 installs it" >&2; exit 1; }
done
kali_fetch "$kali_keyring" "$kali/keyring.gpg"
index=main/binary-amd64/Packages.gz
# Up to five tries, each from InRelease on, for a mirror caught mid-sync. A
# bad signature isn't that: it stops at once.
tries=0
while :; do
    tries=$((tries + 1))
    mirror=$(kali_mirror "$kali_archive/dists/kali-rolling/InRelease" "$kali/InRelease")
    gpgv --status-fd 3 --keyring "$kali/keyring.gpg" --output "$kali/Release" "$kali/InRelease" \
        3>"$kali/status" >/dev/null 2>&1 || :
    # VALIDSIG's last field: the fingerprint of the signing key's primary key.
    awk -v key="$kali_key" '$1 == "[GNUPG:]" && $2 == "VALIDSIG" && $NF == key { found = 1 } END { exit !found }' \
        "$kali/status" || { echo "Kali's archive isn't signed by Kali's archive key ($kali_key)" >&2; exit 1; }
    # Kali publishes it gzipped only.
    kali_fetch "$mirror/dists/kali-rolling/$index" "$kali/Packages.gz"
    want=$(kali_hash_in_release "$kali/Release" "$index")
    if [ -n "$want" ] && [ "$(sha256sum "$kali/Packages.gz" | cut -d' ' -f1)" = "$want" ]; then
        break
    fi
    [ "$tries" -lt 5 ] || { echo "Packages.gz from Kali's archive isn't the file its signed index names (5 tries; last mirror $mirror)" >&2; exit 1; }
    echo "warning: Kali's mirror $mirror is part-way through a sync; trying again" >&2
    sleep 10
done
gzip -dc "$kali/Packages.gz" >"$kali/Packages"
read -r filename sha <<FOUND
$(awk '/^Package: / { inside = ($2 == "kali-themes-common") } inside && /^Filename: / { file = $2 } inside && /^SHA256: / { sha = $2 } /^$/ && file != "" && sha != "" { print file, sha; exit }' "$kali/Packages")
FOUND
[ -n "${filename:-}" ] || { echo "Kali's archive has no kali-themes-common" >&2; exit 1; }
kali_fetch "$mirror/$filename" "$kali/themes.deb"
kali_check "$kali/themes.deb" "$sha"
dpkg-deb -x "$kali/themes.deb" "$kali/themes"
echo "Kali's look: ${filename##*/}"

# Nexus Terminal: the source of what's taken from it, for its licence (GPL-3+):
# which source package it is goes into the layer, with the package's
# copyright file, and collect-sources.sh publishes that source with the
# desktops. Kali's archive keeps only its latest version, so the source is
# kept now, from the same signed index and mirror as the package, in
# $WT_KALI_SOURCES (build-runtime.sh sets it; run by itself, this keeps none).
read -r kali_source kali_version <<FOUND
$(awk 'BEGIN { RS = ""; FS = "\n" }
{
    p = ""; v = ""; s = ""
    for (i = 1; i <= NF; i++) {
        if ($i ~ /^Package: /) p = substr($i, 10)
        else if ($i ~ /^Version: /) v = substr($i, 10)
        else if ($i ~ /^Source: /) s = substr($i, 9)
    }
    if (p != "kali-themes-common") next
    sv = v
    if (s == "") s = p
    else if (s ~ / \(/) { sv = s; sub(/.*\(/, "", sv); sub(/\).*/, "", sv); sub(/ .*/, "", s) }
    print s, sv
    exit
}' "$kali/Packages")
FOUND
[ -n "${kali_version:-}" ] || { echo "Kali's archive doesn't say kali-themes-common's version" >&2; exit 1; }
# Not beside its copyright file: build-runtime.sh clears /usr/share/doc of
# everything but copyright files.
mkdir -p "$root/usr/share/doc/kali-themes-common" "$root/usr/share/wt-desktop"
printf '%s %s\n' "$kali_source" "$kali_version" >"$root/usr/share/wt-desktop/kali-themes.source"
if [ -f "$kali/themes/usr/share/doc/kali-themes-common/copyright" ]; then
    cp "$kali/themes/usr/share/doc/kali-themes-common/copyright" "$root/usr/share/doc/kali-themes-common/"
fi
if [ -n "${WT_KALI_SOURCES:-}" ]; then
    keep=$WT_KALI_SOURCES/$kali_source-${kali_version#*:}
    if [ ! -f "$keep/complete" ]; then
        sources_index=main/source/Sources.gz
        kali_fetch "$mirror/dists/kali-rolling/$sources_index" "$kali/Sources.gz"
        kali_check "$kali/Sources.gz" "$(kali_hash_in_release "$kali/Release" "$sources_index")"
        gzip -dc "$kali/Sources.gz" >"$kali/Sources"
        # "dir <Directory>", then "file <sha256> <name>" for each file.
        awk -v src="$kali_source" -v ver="$kali_version" 'BEGIN { RS = ""; FS = "\n" }
        {
            p = ""; v = ""; d = ""; n = 0; sums = 0
            for (i = 1; i <= NF; i++) {
                if ($i ~ /^ /) {
                    if (sums) { split($i, f, " "); files[++n] = f[1] " " f[3] }
                    continue
                }
                sums = ($i ~ /^Checksums-Sha256:/)
                if ($i ~ /^Package: /) p = substr($i, 10)
                else if ($i ~ /^Version: /) v = substr($i, 10)
                else if ($i ~ /^Directory: /) d = substr($i, 12)
            }
            if (p == src && v == ver) {
                print "dir", d
                for (j = 1; j <= n; j++) print "file", files[j]
                exit
            }
        }' "$kali/Sources" >"$kali/source-files"
        grep -q '^file ' "$kali/source-files" ||
            { echo "Kali's archive has no source for $kali_source $kali_version" >&2; exit 1; }
        rm -rf "$keep.part"
        mkdir -p "$keep.part"
        directory=$(sed -n 's/^dir //p' "$kali/source-files")
        while read -r kind sum name; do
            [ "$kind" = file ] || continue
            kali_fetch "$mirror/$directory/$name" "$keep.part/$name"
            kali_check "$keep.part/$name" "$sum"
        done <"$kali/source-files"
        rm -rf "$keep"
        mv "$keep.part" "$keep"
        touch "$keep/complete"
    fi
    echo "Kali's look's source: $kali_source $kali_version, kept in $keep"
fi

for theme in Kali-Dark Kali-Orange-Dark; do
    rm -rf "$root/usr/share/themes/$theme"
    cp -a "$kali/themes/usr/share/themes/$theme" "$root/usr/share/themes/"
done
for icons in Flat-Remix-Blue-Dark Flat-Remix-Orange-Dark; do
    rm -rf "$root/usr/share/icons/$icons"
    cp -a "$kali/themes/usr/share/icons/$icons" "$root/usr/share/icons/"
done
# The orange ones (Ubuntu's) in Yaru's orange, #FF7446 (the accent of
# Mint-Y-Yaru and Windows-11-Yaru), not Flat-Remix's #FD7D00: every shade of
# it moved to match (src/recolour.py). Their Desktop folder fades into
# Ubuntu's aubergine, #77216F, as the blue one fades into purple. Under their
# names still; only Ubuntu's look uses them.
desktop=$root/usr/share/icons/Flat-Remix-Orange-Dark/places/scalable/folder-desktop.svg
grep -q '<stop stop-color="#b25800" offset="0"/><stop stop-color="#fd7d00" offset="1"/>' "$desktop" || { echo "Flat-Remix-Orange-Dark's Desktop folder isn't the one this recolours: $desktop" >&2; exit 1; }
sed -i 's|<stop stop-color="#b25800" offset="0"/><stop stop-color="#fd7d00" offset="1"/>|<stop stop-color="#fd7d00" offset="0"/><stop stop-color="#77216f" offset="1"/>|' "$desktop"
python3 -I "$here/src/recolour.py" "$root/usr/share/themes/Kali-Orange-Dark" '#fd7d00' '#ff7446'
python3 -I "$here/src/recolour.py" "$root/usr/share/icons/Flat-Remix-Orange-Dark" '#fd7d00' '#ff7446'
# Ubuntu's logo, the menu button's (session.sh), in the orange too: the set
# inherits Flat-Remix-Blue-Dark's, in Flat-Remix's red, #D72E2E.
logo=$root/usr/share/icons/Flat-Remix-Blue-Dark/apps/scalable/distributor-logo-ubuntu.svg
grep -q '#d72e2e' "$logo" || { echo "Flat-Remix's Ubuntu logo isn't the one this recolours: $logo" >&2; exit 1; }
sed 's/#d72e2e/#ff7446/g' "$logo" >"$root/usr/share/icons/Flat-Remix-Orange-Dark/apps/scalable/distributor-logo-ubuntu.svg"
# Kali's own icons (its logo and menu's) stay Kali's, though Flat-Remix has
# them: not shown outside Kali (apply_look).
install -D -m 644 "$kali/themes/usr/share/doc/kali-themes-common/copyright" \
    "$root/usr/share/doc/kali-themes-common/copyright"

# Kali's settings (kali-themes' /etc/xdg/xfce4, GPL-3.0+), as defaults, less
# what a desktop in WSL has no use for or that's Kali's own: its panel's VPN
# address (a script of Kali's), power and screen locking, the root terminal
# and PowerShell launchers, and its menu's links to Kali's websites. Xfce 4.20
# has no "text editor" launcher, which Kali's panel names: Mousepad, by name.
# The panel: across the top, as Kali has it.
cp "$here/layers/xfce/panel.xml" "$settings/xfce4-panel.xml"
cat >"$settings/xsettings.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>

<channel name="xsettings" version="1.0">
  <property name="Net" type="empty">
    <property name="ThemeName" type="string" value="Kali-Dark"/>
    <property name="IconThemeName" type="string" value="Flat-Remix-Blue-Dark"/>
  </property>
  <property name="Xft" type="empty">
    <property name="HintStyle" type="string" value="hintslight"/>
    <property name="Hinting" type="int" value="1"/>
    <property name="RGBA" type="string" value="rgb"/>
    <property name="Antialias" type="int" value="1"/>
  </property>
  <property name="Gtk" type="empty">
    <property name="CursorThemeName" type="string" value="Adwaita"/>
    <property name="CursorThemeSize" type="int" value="24"/>
    <property name="FontName" type="string" value="Cantarell 11"/>
    <property name="MonospaceFontName" type="string" value="Fira Code Medium 10"/>
    <property name="ButtonImages" type="bool" value="true"/>
    <property name="MenuImages" type="bool" value="true"/>
  </property>
  <property name="Xfce" type="empty">
    <property name="SyncThemes" type="bool" value="true"/>
  </property>
</channel>
XML
cat >"$settings/xfwm4.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>

<channel name="xfwm4" version="1.0">
  <property name="general" type="empty">
    <property name="button_layout" type="string" value="O|HMC"/>
    <property name="theme" type="string" value="Kali-Dark"/>
    <property name="title_font" type="string" value="Cantarell Bold 9"/>
    <property name="easy_click" type="string" value="Super"/>
    <property name="workspace_count" type="int" value="4"/>
    <property name="cycle_workspaces" type="bool" value="false"/>
    <property name="scroll_workspaces" type="bool" value="false"/>
    <property name="wrap_windows" type="bool" value="false"/>
    <property name="box_resize" type="bool" value="true"/>
    <property name="cycle_raise" type="bool" value="true"/>
    <property name="borderless_maximize" type="bool" value="false"/>
    <property name="use_compositing" type="bool" value="false"/>
    <property name="workspace_names" type="array">
      <value type="string" value="1"/>
      <value type="string" value="2"/>
      <value type="string" value="3"/>
      <value type="string" value="4"/>
      <value type="string" value="5"/>
      <value type="string" value="6"/>
      <value type="string" value="7"/>
      <value type="string" value="8"/>
      <value type="string" value="9"/>
      <value type="string" value="0"/>
    </property>
  </property>
</channel>
XML
cat >"$settings/xfce4-desktop.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>

<channel name="xfce4-desktop" version="1.0">
  <property name="desktop-icons" type="empty">
    <property name="style" type="int" value="2"/>
    <property name="file-icons" type="empty">
      <property name="show-home" type="bool" value="true"/>
      <property name="show-filesystem" type="bool" value="true"/>
      <property name="show-removable" type="bool" value="true"/>
      <property name="show-trash" type="bool" value="true"/>
    </property>
    <property name="icon-size" type="uint" value="48"/>
    <property name="tooltip-size" type="double" value="64.000000"/>
  </property>
</channel>
XML
mkdir -p "$root/etc/xdg/xfce4/whiskermenu"
cat >"$root/etc/xdg/xfce4/whiskermenu/defaults.rc" <<'RC'
item-icon-size=2
category-icon-size=1
hover-switch-category=true
launcher-show-description=false
button-icon=org.xfce.panel.whiskermenu
position-search-alternate=false
position-categories-alternate=true
position-profile-alternate=true
load-hierarchy=true
menu-width=570
menu-height=700
favorites=xfce4-terminal-emulator.desktop,xfce4-file-manager.desktop,org.xfce.mousepad.desktop,xfce4-web-browser.desktop
command-settings=xfce4-settings-manager
show-command-settings=true
show-command-lockscreen=false
show-command-switchuser=false
show-command-logoutuser=false
show-command-restart=false
show-command-shutdown=false
show-command-suspend=false
show-command-hibernate=false
show-command-logout=true
show-command-menueditor=false
show-command-profile=false
RC
