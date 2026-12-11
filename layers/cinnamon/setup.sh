#!/bin/bash
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# Cinnamon: the Mint-Y-Yaru theme (Mint-Y-Dark with Ubuntu's Yaru colours:
# src/Mint-Y-Yaru.zip, from github.com/adinmaccabee/Mint-Y-Yaru), only the
# Mint-Y icons that are used, and no screen locking (there's no screen to
# lock behind a Remote Desktop window).
# Argument: the layer's root, mounted over the layers below it.
set -euo pipefail
root=$1
here=$(cd "$(dirname "$0")/../.." && pwd)

mkdir -p "$root/usr/share/themes"
rm -rf "$root/usr/share/themes/Mint-Y-Yaru"
busybox unzip -q -o "$here/src/Mint-Y-Yaru.zip" -d "$root/usr/share/themes"
sed -i -e 's/^Name=.*/Name=Mint-Y-Yaru/' -e 's/^GtkTheme=.*/GtkTheme=Mint-Y-Yaru/' \
    -e 's/^MetacityTheme=.*/MetacityTheme=Mint-Y-Yaru/' -e 's/^IconTheme=.*/IconTheme=Mint-Y-Yaru/' \
    -e 's/^CursorTheme=.*/CursorTheme=Yaru/' "$root/usr/share/themes/Mint-Y-Yaru/index.theme"
find "$root/usr/share/themes/Mint-Y-Yaru" -type d -exec chmod 755 {} +
find "$root/usr/share/themes/Mint-Y-Yaru" -type f -exec chmod 644 {} +

# Only the icon themes that are used, of the many each package brings:
# Mint-Y (which its colours inherit from) and Mint-Y-Yaru; of Yaru, only its
# cursor (Mint-Y-Yaru's), not its icons or colours; of Bibata, the one
# cursor the other distributions get.
for theme in "$root"/usr/share/icons/Mint-Y-* "$root"/usr/share/icons/Yaru-* "$root"/usr/share/icons/Bibata-*; do
    case ${theme##*/} in
    Mint-Y-Yaru | Bibata-Modern-Classic) ;;
    *) rm -rf "$theme" ;;
    esac
done
find "$root/usr/share/icons/Yaru" -mindepth 1 -maxdepth 1 ! -name cursors ! -name index.theme -exec rm -rf {} +
sed -i -e 's/^Directories=.*/Directories=/' "$root/usr/share/icons/Yaru/index.theme"

# Terminals open in the user's distribution, not in this runtime (which has
# no apt, and none of their programs): GNOME Terminal's default profile runs
# wt-host instead of the shell, as GNOME's Ptyxis does. Nemo's "Open in
# Terminal" and Ctrl+Alt+T start it too.
mkdir -p "$root/etc/dconf/profile" "$root/etc/dconf/db/local.d"
printf 'user-db:user\nsystem-db:local\n' >"$root/etc/dconf/profile/user"
cat >"$root/etc/dconf/db/local.d/00-windows-terminal" <<'DCONF'
[org/gnome/terminal/legacy/profiles:/:b1dcc9dd-5262-4d8d-a863-c897e6d979b9]
use-custom-command=true
custom-command='/usr/local/bin/wt-host'
DCONF
chroot "$root" dconf update

# Defaults for every user: no locking, and Cinnamon's own warnings about
# software rendering (there's no GPU behind an RDP display) off.
cat >"$root/usr/share/glib-2.0/schemas/90_windows-terminal-cinnamon.gschema.override" <<'OVERRIDE'
[org.cinnamon.desktop.screensaver]
lock-enabled=false
idle-activation-enabled=false

[org.cinnamon.desktop.session]
idle-delay=uint32 0

[org.cinnamon.settings-daemon.plugins.power]
sleep-display-ac=0
sleep-inactive-ac-timeout=0

OVERRIDE

# Settings > Backgrounds: the distribution's own wallpapers, as its desktop
# offers them (wt-wallpaper fetches them, and lists them in the session's
# XDG_DATA_DIRS), not GNOME's, which packages here pull in and which
# Cinnamon shows one to a collection. Cinnamon only reads
# /usr/share/gnome-background-properties, and names each list by the last
# word of its file name; the session's lists are read too, named for their
# distribution or release (Ubuntu's ubuntu-wallpapers.xml is "Ubuntu", and
# resolute-wallpapers.xml "Resolute", as Mint's are named by release).
for package in $(chroot "$root" dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' 'gnome-backgrounds*' 2>/dev/null |
    awk '$1 == "ii" { print $2 }'); do
    chroot "$root" dpkg-query -L "$package" | while read -r path; do
        [ ! -f "$root$path" ] || rm -f "$root$path"
    done
done
python3 - "$root/usr/share/cinnamon/cinnamon-settings/modules/cs_backgrounds.py" <<'PY'
import sys
path = sys.argv[1]
source = open(path).read()
old = '''        properties_dir = "/usr/share/gnome-background-properties"
        backgrounds = []
        if os.path.exists(properties_dir):
            for i in os.listdir(properties_dir):
                if i.endswith(".xml"):
                    xml_path = os.path.join(properties_dir, i)
                    display_name = i.replace(".xml", "").replace("-", " ").replace("_", " ").split(" ")[-1].capitalize()
'''
new = '''        backgrounds = []
        # Nexus Terminal: the session's lists too (XDG_DATA_DIRS: the
        # distribution's, fetched by wt-wallpaper as <hash>-<name>.xml),
        # named without that hash or a "-wallpapers" or "-backgrounds" ending.
        properties_dirs = []
        for data_dir in ["/usr/share"] + os.environ.get("XDG_DATA_DIRS", "").split(":"):
            properties_dir = os.path.realpath(os.path.join(data_dir or "/usr/share", "gnome-background-properties"))
            if properties_dir not in properties_dirs and os.path.isdir(properties_dir):
                properties_dirs.append(properties_dir)
        for properties_dir in properties_dirs:
            for i in sorted(os.listdir(properties_dir)):
                if i.endswith(".xml"):
                    xml_path = os.path.join(properties_dir, i)
                    stem = i[:-len(".xml")]
                    if re.match(r"^[0-9a-f]{8}-", stem):
                        stem = stem[9:]
                    stem = re.sub(r"[-_](wallpapers|backgrounds)$", "", stem)
                    display_name = stem.replace("-", " ").replace("_", " ").split(" ")[-1].capitalize()
'''
assert source.count(old) == 1, "cs_backgrounds.py has changed: look at this patch again"
source = source.replace(old, new)
# Slideshows (a list's .xml entries, like Ubuntu's community slideshow)
# aren't pictures, and Cinnamon would show each as a broken one.
old = '''                        if "filename" in wallpaperData and wallpaperData["filename"] != "" and os.path.exists('''
new = '''                        if "filename" in wallpaperData and wallpaperData["filename"] != "" and not wallpaperData["filename"].endswith(".xml") and os.path.exists('''
assert source.count(old) == 1, "cs_backgrounds.py has changed: look at this patch again"
source = source.replace(old, new)
if "\nimport re\n" not in source:
    source = source.replace("\nimport os\n", "\nimport os\nimport re\n", 1)
    assert "\nimport re\n" in source, "cs_backgrounds.py has changed: look at this patch again"
open(path, "w").write(source)
PY

# The panel's pinned applications: Cinnamon's own, as Mint has them (Files,
# Firefox, Terminal), with Firefox by Mozilla's ID (see wt-mozilla): its own
# name is Mint's and Ubuntu's package's ('firefox.desktop'), which lost it.
# The default, so the user's own pins stay.
python3 - "$root/usr/share/cinnamon/applets/grouped-window-list@cinnamon.org/settings-schema.json" <<'PY'
import json, sys
path = sys.argv[1]
schema = json.load(open(path))
assert "pinned-apps" in schema, "grouped-window-list's settings have changed: look at this again"
schema["pinned-apps"]["default"] = [
    "nemo.desktop", "org.mozilla.firefox.desktop", "org.gnome.Terminal.desktop",
]
json.dump(schema, open(path, "w"), indent=4)
PY
