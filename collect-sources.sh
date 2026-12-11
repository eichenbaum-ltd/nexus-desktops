#!/bin/bash
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# Collects the source of everything in the desktops (bundle/), which is
# published beside them, for the licences of what's in them (the GPL's above
# all): run as root in the build distribution, after build-runtime.sh, with
# its work folder. build-desktops.ps1 runs it after each build: Ubuntu's and
# Debian's archives drop a package's source some time after a newer version
# replaces it, so it's fetched while it's still there, and kept.
#
#   collect-sources.sh /var/tmp/nexus-build
#
# For each layer, in <work>/sources/lists/<layer>-<version>.list:
#   ubuntu <source> <version>   a source package from Ubuntu's archive, of a
#                               package the layer added (one its parent has is
#                               listed with the parent)
#   file <path>                 a file under <work>/sources: a source tarball,
#                               a patch, Kali's theme's source, a theme of
#                               ours with the script that recoloured one
# and the same for what's beside the layers (tools.list: BusyBox, from the
# build distribution's own Debian, and zstd), and splashes.list: which
# distribution's packages each boot splash's pictures came from (unchanged,
# not compiled: the pictures are their own source). The files themselves are in
# <work>/sources: pool/ubuntu, pool/debian and extra/, kept between runs, so
# that only what's new is downloaded. It stops, saying what, if anything
# can't be found.

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=${1:?usage: collect-sources.sh <work folder>}
bundle=${2:-$here/bundle}
sources=$work/sources
lists=$sources/lists
missing=$sources/missing
mkdir -p "$sources/pool/ubuntu" "$sources/pool/debian" "$sources/extra" "$lists"
: >"$missing"

[ -f "$bundle/layers.txt" ] || { echo "no $bundle/layers.txt: build the desktops first" >&2; exit 1; }

# What build-runtime.sh builds from, read from it rather than copied.
setting() {
    sed -n "s/^$1=//p" "$here/build-runtime.sh" | head -n 1
}
mirror=$(setting mirror)
suite=$(setting suite)
xrdp_tag=$(setting xrdp_tag)
xorgxrdp_tag=$(setting xorgxrdp_tag)
zstd_tag=$(sed -n 's/.*--branch \(v[0-9.]*\) https:\/\/github.com\/facebook\/zstd.*/\1/p' "$here/build-runtime.sh" | head -n 1)
[ -n "$mirror" ] && [ -n "$suite" ] && [ -n "$xrdp_tag" ] && [ -n "$xorgxrdp_tag" ] && [ -n "$zstd_tag" ] ||
    { echo "couldn't read the mirror, suite and tags from build-runtime.sh" >&2; exit 1; }

parent_of() {
    if [ -f "$here/layers/$1/parent" ]; then
        cat "$here/layers/$1/parent"
    fi
}

# A layer's package database: its own, or the nearest layer below's (one
# that installs nothing leaves it as it was).
status_of() {
    local name=$1
    while [ -n "$name" ]; do
        if [ -f "$work/layers/$name/var/lib/dpkg/status" ]; then
            printf '%s\n' "$work/layers/$name/var/lib/dpkg/status"
            return
        fi
        name=$(parent_of "$name")
    done
}

# "<source> <version>" for each package installed, sorted.
sources_in() {
    [ -n "$1" ] || return 0
    awk 'BEGIN { RS = ""; FS = "\n" }
    {
        p = ""; v = ""; s = ""; installed = 0
        for (i = 1; i <= NF; i++) {
            if ($i ~ /^Package: /) p = substr($i, 10)
            else if ($i ~ /^Version: /) v = substr($i, 10)
            else if ($i ~ /^Source: /) s = substr($i, 9)
            else if ($i ~ /^Status: / && $i ~ / installed$/) installed = 1
        }
        if (!installed || p == "") next
        sv = v
        if (s == "") s = p
        else if (s ~ / \(/) { sv = s; sub(/.*\(/, "", sv); sub(/\).*/, "", sv); sub(/ .*/, "", s) }
        print s, sv
    }' "$1" | LC_ALL=C sort -u
}

# Source packages, with apt-get source --download-only into a pool folder,
# from a list of the archive's deb-src lines; apt's own state for it is kept
# in <work>/sources/apt/<archive>, apart from the build distribution's.
fetch_sources() {
    local archive=$1 pool=$2 wanted=$3 state=$sources/apt/$1
    mkdir -p "$state/lists/partial" "$state/cache/archives/partial"
    cat >"$state/sources.list"
    : >"$state/status"
    local opts=(-q -o "Dir::Etc::SourceList=$state/sources.list" -o "Dir::Etc::SourceParts=$state/none"
        -o "Dir::State::Lists=$state/lists" -o "Dir::State::status=$state/status" -o "Dir::Cache=$state/cache"
        -o "APT::Get::Only-Source=true" -o "Acquire::Languages=none")
    apt-get "${opts[@]}" update >/dev/null
    local source version
    while read -r source version; do
        [ -n "$source" ] || continue
        # A source package's files are named for its version without the epoch.
        [ -f "$pool/${source}_${version#*:}.dsc" ] && continue
        if ! (cd "$pool" && apt-get "${opts[@]}" source --download-only "$source=$version" >/dev/null 2>"$state/error"); then
            # Replaced since the layer was built: Ubuntu's from Launchpad.
            if [ "$archive" = ubuntu ] && launchpad_source "$source" "$version" "$pool" 2>"$state/error"; then
                echo "  $source $version: from Launchpad (no longer in the archive)"
                continue
            fi
            echo "$archive $source $version: $(tail -n 1 "$state/error")" >>"$missing"
        fi
    done <"$wanted"
}

# A source package Ubuntu's archive no longer has (a newer version replaced
# it since the layer was built) from Launchpad, which keeps every version
# ever published: its files, by the publishing record's own list, into the
# pool, each checked against the .dsc's SHA-256. Prints why, if it can't.
launchpad_source() {
    python3 -I - "$1" "$2" "$3" <<'PYTHON'
import hashlib, json, os, re, sys, urllib.parse, urllib.request
source, version, pool = sys.argv[1:4]
api = "https://api.launchpad.net/1.0/ubuntu/+archive/primary"
def get(url):
    request = urllib.request.Request(url, headers={"Accept": "application/json", "User-Agent": "nexus-collect-sources"})
    with urllib.request.urlopen(request, timeout=120) as response:
        return response.read()
written = []
try:
    query = urllib.parse.urlencode({"ws.op": "getPublishedSources", "source_name": source,
                                    "version": version, "exact_match": "true"})
    entries = json.loads(get(f"{api}?{query}"))["entries"]
    if not entries:
        sys.exit("Launchpad has no such version either")
    urls = json.loads(get(entries[0]["self_link"] + "?ws.op=sourceFileUrls"))
    names = {urllib.parse.unquote(u.rsplit("/", 1)[-1]): u for u in urls}
    dsc = next((n for n in names if n.endswith(".dsc")), None)
    if not dsc:
        sys.exit("Launchpad lists no .dsc")
    dsc_data = get(names[dsc])
    # The .dsc's Checksums-Sha256: every other file must match it.
    wanted, inside = {}, False
    for line in dsc_data.decode("utf-8", "replace").splitlines():
        if line.startswith("Checksums-Sha256:"):
            inside = True
            continue
        if inside and line.startswith(" "):
            fields = line.split()
            if len(fields) == 3:
                wanted[fields[2]] = fields[0]
            continue
        inside = False
    if set(wanted) != set(names) - {dsc}:
        sys.exit("Launchpad's files aren't the ones its .dsc names")
    for name, url in names.items():
        data = dsc_data if name == dsc else get(url)
        if name != dsc and hashlib.sha256(data).hexdigest() != wanted[name]:
            sys.exit(f"{name} from Launchpad isn't the file its .dsc names")
        written.append(os.path.join(pool, name + ".part"))
        with open(written[-1], "wb") as out:
            out.write(data)
    # The .dsc last, so that it being there means the rest are.
    for name in sorted(names, key=lambda n: n == dsc):
        os.replace(os.path.join(pool, name + ".part"), os.path.join(pool, name))
    written = []
except Exception as e:
    sys.exit(" ".join(str(e).split()) or type(e).__name__)
finally:
    # A file that failed its check, or the ones before it: none left half done.
    for part in written:
        try:
            os.remove(part)
        except OSError:
            pass
PYTHON
}

# A git tag's tree (with its submodules), as <name>.tar.gz in extra/, made
# once; patches, if given, applied first.
tarball() {
    local name=$1 url=$2 tag=$3
    shift 3
    [ -f "$sources/extra/$name.tar.gz" ] && return
    local tree=$sources/tmp/$name
    rm -rf "$tree"
    mkdir -p "$sources/tmp"
    git clone -q -c advice.detachedHead=false --depth 1 --branch "$tag" --recurse-submodules --shallow-submodules "$url" "$tree"
    local patch
    for patch in "$@"; do
        patch -s -d "$tree" -p1 --forward <"$patch"
    done
    tar -C "$sources/tmp" --exclude=.git --sort=name --owner=0 --group=0 --numeric-owner \
        --mtime='2000-01-01 00:00Z' -czf "$sources/extra/$name.tar.gz.part" "$name"
    mv "$sources/extra/$name.tar.gz.part" "$sources/extra/$name.tar.gz"
    rm -rf "$tree"
}

# The xrdp layer must have been built with the patches there are now: the
# source published is xrdp with those.
xrdp_patches=()
for patch in "$here"/src/xrdp-*.patch; do
    [ -f "$patch" ] && xrdp_patches+=("$patch")
done
if [ -f "$work/layers/xrdp.done" ]; then
    for patch in "${xrdp_patches[@]}"; do
        if [ "$patch" -nt "$work/layers/xrdp.done" ]; then
            echo "${patch##*/} is newer than the xrdp layer: rebuild it first (build-desktops.ps1 -Layer xrdp)" >&2
            exit 1
        fi
    done
fi

echo "Listing each layer's packages..."
ubuntu_wanted=$sources/ubuntu-wanted
: >"$ubuntu_wanted"
while read -r name version _; do
    case $name in '' | '#'*) continue ;; esac
    parent=$(parent_of "$name")
    status=$(status_of "$name")
    [ -n "$status" ] || { echo "the $name layer has no package database in $work/layers" >&2; exit 1; }
    parent_status=
    if [ -n "$parent" ]; then
        parent_status=$(status_of "$parent")
    fi
    list=$lists/$name-$version.list
    {
        LC_ALL=C comm -23 <(sources_in "$status") <(sources_in "$parent_status") | sed 's/^/ubuntu /'
        case $name in
        xrdp)
            hash=$(cat "${xrdp_patches[@]}" | sha256sum | cut -c1-12)
            echo "file extra/xrdp-$xrdp_tag-nexus-$hash.tar.gz"
            echo "file extra/xorgxrdp-$xorgxrdp_tag.tar.gz"
            for patch in "${xrdp_patches[@]}"; do
                echo "file extra/patches/${patch##*/}"
            done
            ;;
        cinnamon)
            # Ours, from github.com/adinmaccabee/Mint-Y-Yaru: Mint-Y-Dark
            # (Linux Mint's, GPL-3), recoloured.
            echo "file extra/Mint-Y-Yaru.zip"
            ;;
        xfce)
            echo "file extra/recolour.py"
            record=$work/layers/xfce/usr/share/wt-desktop/kali-themes.source
            [ -f "$record" ] || { echo "the xfce layer doesn't say which Kali theme it has: rebuild it (build-desktops.ps1 -Layer xfce)" >&2; exit 1; }
            read -r kali_source kali_version <"$record"
            kept=kali/$kali_source-${kali_version#*:}
            [ -f "$sources/$kept/complete" ] || { echo "Kali's theme's source ($kali_source $kali_version) wasn't kept: rebuild the xfce layer (build-desktops.ps1 -Layer xfce)" >&2; exit 1; }
            for file in "$sources/$kept"/*; do
                [ "${file##*/}" = complete ] || echo "file $kept/${file##*/}"
            done
            ;;
        esac
        # Patched packages (layers/<name>/patched): their patches too.
        if [ -f "$here/layers/$name/patched" ]; then
            sed 's/#.*//' "$here/layers/$name/patched" | xargs -n 1 | sed -n '2,$p' | while read -r patch; do
                case $patch in *.patch) echo "file extra/patches/$patch" ;; esac
            done
        fi
    } >"$list.part"
    mv "$list.part" "$list"
    { grep '^ubuntu ' "$list" || true; } | cut -d' ' -f2- >>"$ubuntu_wanted"
    printf '  %-9s %5d source packages\n' "$name" "$(grep -c '^ubuntu ' "$list" || true)"
done <"$bundle/layers.txt"

echo "Fetching their source from Ubuntu's archive (only what's new)..."
keyring=$work/layers/base/usr/share/keyrings/ubuntu-archive-keyring.gpg
[ -f "$keyring" ] || { echo "the base layer has no Ubuntu archive keyring ($keyring)" >&2; exit 1; }
LC_ALL=C sort -u -o "$ubuntu_wanted" "$ubuntu_wanted"
for pocket in "$suite" "$suite-updates" "$suite-security"; do
    echo "deb-src [signed-by=$keyring] $mirror $pocket main universe"
done | fetch_sources ubuntu "$sources/pool/ubuntu" "$ubuntu_wanted"

echo "Fetching the tools' source..."
# BusyBox: the build distribution's own (build-runtime.sh copies its binary).
. /etc/os-release
busybox=$(dpkg-query -W -f '${source:Package} ${source:Version}\n' busybox-static)
debian_wanted=$sources/debian-wanted
printf '%s\n' "$busybox" >"$debian_wanted"
debian_keyring=/usr/share/keyrings/debian-archive-keyring.gpg
{
    echo "deb-src [signed-by=$debian_keyring] http://deb.debian.org/debian $VERSION_CODENAME main"
    echo "deb-src [signed-by=$debian_keyring] http://deb.debian.org/debian $VERSION_CODENAME-updates main"
    echo "deb-src [signed-by=$debian_keyring] http://deb.debian.org/debian-security $VERSION_CODENAME-security main"
} | fetch_sources debian "$sources/pool/debian" "$debian_wanted"
tarball "zstd-$zstd_tag" https://github.com/facebook/zstd "$zstd_tag"
{
    echo "debian $busybox"
    echo "file extra/zstd-$zstd_tag.tar.gz"
} >"$lists/tools.list"

echo "Fetching xrdp's and xorgxrdp's source..."
mkdir -p "$sources/extra/patches"
# Ours, as they're used: Cinnamon's theme, and the script that recolours
# Kali's theme and icons for Ubuntu's Xfce (layers/xfce/setup.sh).
cp "$here/src/Mint-Y-Yaru.zip" "$here/src/recolour.py" "$sources/extra/"
for patch in "${xrdp_patches[@]}"; do
    cp "$patch" "$sources/extra/patches/"
done
for list in "$here"/layers/*/patched; do
    [ -f "$list" ] || continue
    sed 's/#.*//' "$list" | xargs -n 1 | while read -r patch; do
        case $patch in *.patch) cp "$here/src/$patch" "$sources/extra/patches/" ;; esac
    done
done
hash=$(cat "${xrdp_patches[@]}" | sha256sum | cut -c1-12)
tarball "xrdp-$xrdp_tag-nexus-$hash" https://github.com/neutrinolabs/xrdp "$xrdp_tag" "${xrdp_patches[@]}"
tarball "xorgxrdp-$xorgxrdp_tag" https://github.com/neutrinolabs/xorgxrdp "$xorgxrdp_tag"
rm -rf "$sources/tmp"

# The boot splashes: the packages each one's pictures came from, as
# build-splashes.py and build-runtime.sh write them in it.
for splash in "$bundle"/splash-*.txt; do
    [ -f "$splash" ] || continue
    printf '%s: %s\n' "${splash##*/}" "$(sed -n 's/^# \(.*boot splash\)/\1/p' "$splash" | head -n 1)"
done >"$lists/splashes.list"

# Every file a list names must be there.
for list in "$lists"/*.list; do
    while read -r kind rest; do
        [ "$kind" = file ] || continue
        [ -f "$sources/$rest" ] || echo "file $rest (in ${list##*/})" >>"$missing"
    done <"$list"
done

if [ -s "$missing" ]; then
    echo "Some sources couldn't be found:" >&2
    sed 's/^/  /' "$missing" >&2
    exit 1
fi
du -sh "$sources/pool/ubuntu" "$sources/pool/debian" "$sources/extra" 2>/dev/null || true
echo "Done: the sources are in $sources."
