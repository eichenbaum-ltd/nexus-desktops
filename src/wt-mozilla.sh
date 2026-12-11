#!/bin/sh
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# Fetches Firefox and Thunderbird from Mozilla for the desktop, the first
# time and then monthly, into /opt/wt-apps (kept between versions; see
# namespace_setup in WslEnhancedSession.cpp), and adds them to the menu.
# Ubuntu's own are snaps, which can't run here, and Mozilla's builds can't be
# shipped with the desktop. Unpinned, as Mozilla's builds change: HTTPS from
# Mozilla's own host, the same trust as downloading them in a browser. Runs as
# root. Argument: the desktop (startwm.sh's DESKTOP); Fedora's has no mail
# app and SUSE's has Evolution, so no Thunderbird there (and one fetched
# before is taken away).
apps=/opt/wt-apps
desktop=${1:-}

# Fetches Mozilla product $2 (download.mozilla.org's name for it) into
# $apps/$1, unless it's there and less than a month old. Prints nothing;
# fails if it couldn't (and leaves what was there).
fetch() {
    name=$1 product=$2
    fetched=$apps/$name/.fetched
    if [ -x "$apps/$name/$name/$name" ] && [ -e "$fetched" ] && [ -z "$(find "$fetched" -mtime +30)" ]; then
        return 0
    fi

    work=$apps/.$name-new
    rm -rf "$work"
    mkdir -p "$work" "$apps/$name"
    curl -fsSL --proto =https --proto-redir =https --max-time 1800 --max-filesize 300000000 -o "$work/download" \
        "https://download.mozilla.org/?product=$product&os=linux64&lang=en-US" &&
        # .tar.xz or .tar.bz2: tar tells them apart.
        tar -xf "$work/download" -C "$work" &&
        [ -x "$work/$name/$name" ] || {
        rm -rf "$work"
        return 1
    }

    # Updated by fetching again: they can't update themselves in a folder
    # only root can write.
    mkdir -p "$work/$name/distribution"
    printf '{ "policies": { "DisableAppUpdate": true } }\n' >"$work/$name/distribution/policies.json"

    rm -rf "$apps/$name/old"
    [ ! -e "$apps/$name/$name" ] || mv "$apps/$name/$name" "$apps/$name/old"
    mv "$work/$name" "$apps/$name/$name"
    rm -rf "$apps/$name/old" "$work"
    : >"$fetched"
}

# Its icons, where the desktops look for an application's: $1's, as $2.
icons() {
    for size in 16 32 48 64 128; do
        for icon in "$apps/$1/$1/browser/chrome/icons/default/default$size.png" "$apps/$1/$1/chrome/icons/default/default$size.png"; do
            if [ -f "$icon" ]; then
                mkdir -p "$apps/share/icons/hicolor/${size}x$size/apps"
                cp -f "$icon" "$apps/share/icons/hicolor/${size}x$size/apps/$2.png"
            fi
        done
    done
}

mkdir -p "$apps/share/applications"

# Menu entries are written last, so that each is only there once it can run,
# under Mozilla's own IDs: Ubuntu's GNOME hides firefox.desktop, the snap's.
# Written in place rather than renamed there: GNOME only notices a new file.
if fetch firefox firefox-latest-ssl; then
    icons firefox org.mozilla.firefox
    rm -f "$apps/share/applications/firefox.desktop"
    cat >"$apps/share/applications/org.mozilla.firefox.desktop" <<'DESKTOP'
[Desktop Entry]
Version=1.0
Type=Application
Name=Firefox
GenericName=Web Browser
Comment=Browse the Web
Exec=/opt/wt-apps/firefox/firefox/firefox %u
Icon=org.mozilla.firefox
Terminal=false
Categories=GNOME;GTK;Network;WebBrowser;
MimeType=text/html;text/xml;application/xhtml+xml;x-scheme-handler/http;x-scheme-handler/https;application/pdf;
StartupNotify=true
StartupWMClass=firefox
Actions=new-window;new-private-window;

[Desktop Action new-window]
Name=New Window
Exec=/opt/wt-apps/firefox/firefox/firefox --new-window %u

[Desktop Action new-private-window]
Name=New Private Window
Exec=/opt/wt-apps/firefox/firefox/firefox --private-window %u
DESKTOP
fi

# Fedora and Enterprise Linux carry no mail app, and SUSE's is Evolution.
if [ "$desktop" = fedora ] || [ "$desktop" = el ] || [ "$desktop" = sle ]; then
    rm -f "$apps/share/applications/org.mozilla.thunderbird.desktop"
    rm -rf "$apps/thunderbird"
elif fetch thunderbird thunderbird-latest-SSL; then
    icons thunderbird org.mozilla.thunderbird
    cat >"$apps/share/applications/org.mozilla.thunderbird.desktop" <<'DESKTOP'
[Desktop Entry]
Version=1.0
Type=Application
Name=Thunderbird
GenericName=Mail Client
Comment=Read and write mail
Exec=/opt/wt-apps/thunderbird/thunderbird/thunderbird %u
Icon=org.mozilla.thunderbird
Terminal=false
Categories=GNOME;GTK;Network;Email;
MimeType=message/rfc822;x-scheme-handler/mailto;text/calendar;text/x-vcard;
StartupNotify=true
StartupWMClass=thunderbird
Actions=compose;

[Desktop Action compose]
Name=Write New Message
Exec=/opt/wt-apps/thunderbird/thunderbird/thunderbird -compose
DESKTOP
fi

chmod -R a+rX "$apps"
# For "Open with": GLib only lists a folder's applications by type from this.
update-desktop-database -q "$apps/share/applications"
