#!/bin/bash
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# Publishes the desktops (bundle/) and their source on GitHub, for Terminal to
# download rather than bring with it: run as root in the build distribution,
# after build-runtime.sh and collect-sources.sh, with the same work folder.
# publish-desktops.ps1 runs it from Windows.
#
#   publish-desktops.sh <work folder> [--new-key]
#
# On github.com/$NEXUS_REPO (eichenbaum-ltd/nexus-desktops), as releases:
#
#   layer-<name>-<version>  a layer: its parts (<name>-x86_64.tar.zst.NN, as
#                           bundle/ has them) and its source
#                           (<name>-source.tar.NN: the source packages and
#                           files its list in <work>/sources/lists names, and
#                           the list). A layer whose version is published
#                           already isn't uploaded again: its version is a
#                           hash of its parts and its parent's version.
#   tools-<hash>            BusyBox and zstd, for the distribution, and their
#                           source
#   splashes-<hash>         the boot splashes, and splashes.list (whose
#                           packages each one's pictures came from)
#   desktops-<date>-<hash>  manifest.json, which names every file above with
#                           its size and SHA-256, and manifest.json.sig
#   compat                  compat.json: for each desktop format Terminal
#                           knows (DESKTOP_FORMAT, 1 now), the manifest it
#                           uses; and compat.json.sig. Moving this pointer is
#                           how a desktop fix reaches every Terminal of that
#                           format, without a new Terminal.
#
# The two .sig files are ECDSA P-256 signatures of SHA-256 hashes, as 64
# bytes (r and s), which Terminal checks with BCryptVerifySignature against
# the public key it has built in. The private key is $NEXUS_SIGNING_KEY
# (/root/.config/nexus-desktops/signing-key.pem): made by the first run with
# --new-key, and needed for every run after. Keep a copy somewhere safe: a
# Terminal only accepts desktops signed with the key it was built with.
#
# A run that's stopped can be run again: what's uploaded already is kept,
# and an asset that's missing, or not the size it should be, is uploaded.

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=${1:?usage: publish-desktops.sh <work folder> [--new-key]}
new_key=
[ "${2:-}" = --new-key ] && new_key=1
bundle=$here/bundle
sources=$work/sources
lists=$sources/lists
repo=${NEXUS_REPO:-eichenbaum-ltd/nexus-desktops}
format=${DESKTOP_FORMAT:-1}
key=${NEXUS_SIGNING_KEY:-/root/.config/nexus-desktops/signing-key.pem}
staging=$work/publish
# GitHub's limit is 2 GiB a release asset.
part_size=1900M

for tool in gh openssl python3 sha256sum split tar; do
    command -v "$tool" >/dev/null || { echo "no $tool: publish-desktops.ps1 installs it" >&2; exit 1; }
done
gh auth status --hostname github.com >/dev/null 2>&1 ||
    { echo "gh isn't signed in to GitHub: publish-desktops.ps1 signs it in" >&2; exit 1; }
[ -f "$bundle/layers.txt" ] || { echo "no $bundle/layers.txt: build the desktops first" >&2; exit 1; }

# -- The signing key.

if [ ! -f "$key" ]; then
    if [ -z "$new_key" ]; then
        echo "no signing key at $key: put it back from your copy, or make a new one with --new-key" >&2
        echo "(a new key needs a Terminal built with its public key: older ones won't accept what it signs)" >&2
        exit 1
    fi
    mkdir -p "$(dirname "$key")"
    chmod 700 "$(dirname "$key")"
    (umask 077 && openssl ecparam -name prime256v1 -genkey -noout -out "$key")
    echo "Made a signing key: $key. Keep a copy somewhere safe, away from this machine."
elif [ -n "$new_key" ]; then
    echo "there's a signing key at $key already: move it away first if you mean to replace it" >&2
    exit 1
fi

# The public key as Windows' BCRYPT_ECCPUBLIC_BLOB (ECS1, 32, X, Y), in
# base64, for Terminal to build in.
public_blob() {
    openssl ec -in "$key" -pubout -outform DER 2>/dev/null | python3 -I -c '
import base64, struct, sys
der = sys.stdin.buffer.read()
point = der[-65:]
assert point[0] == 4, "not an uncompressed P-256 point"
print(base64.b64encode(struct.pack("<II", 0x31534345, 32) + point[1:]).decode())'
}
public=$(public_blob)
printf '%s\n' "$public" >"${key%.pem}.public"

# $1 signed into $1.sig: the 64 bytes r and s, from OpenSSL's DER.
sign() {
    openssl dgst -sha256 -sign "$key" "$1" | python3 -I -c '
import sys
der = sys.stdin.buffer.read()
def integer(data, at):
    assert data[at] == 2
    length = data[at + 1]
    value = int.from_bytes(data[at + 2:at + 2 + length], "big")
    return value, at + 2 + length
assert der[0] == 0x30
at = 2 if der[1] < 0x80 else 3
r, at = integer(der, at)
s, _ = integer(der, at)
sys.stdout.buffer.write(r.to_bytes(32, "big") + s.to_bytes(32, "big"))' >"$1.sig"
    # And checked, before anything signed with it is published.
    python3 -I - "$1" "$1.sig" <<'PYTHON' | openssl dgst -sha256 -verify <(openssl ec -in "$key" -pubout 2>/dev/null) -signature /dev/stdin "$1" >/dev/null
import sys
raw = open(sys.argv[2], "rb").read()
def integer(value):
    data = value.to_bytes(33, "big").lstrip(b"\0")
    if data[0] & 0x80:
        data = b"\0" + data
    return b"\x02" + bytes([len(data)]) + data
body = integer(int.from_bytes(raw[:32], "big")) + integer(int.from_bytes(raw[32:], "big"))
sys.stdout.buffer.write(b"\x30" + bytes([len(body)]) + body)
PYTHON
}

# -- The repository.

if ! gh repo view "$repo" >/dev/null 2>&1; then
    echo "Making $repo (public, with a README for releases to be tagged on)..."
    gh repo create "$repo" --public --add-readme \
        --description "The desktops Nexus Terminal downloads for WSL's Enhanced session, and their source"
fi

url_of() {
    printf 'https://github.com/%s/releases/download/%s/%s\n' "$repo" "$1" "$2"
}

# "<name> <size>" of a release's assets; nothing if there's no such release.
assets_of() {
    gh release view "$1" --repo "$repo" --json assets --jq '.assets[] | "\(.name) \(.size)"' 2>/dev/null || true
}

# A release with these files: made if it isn't there, and given each file
# it hasn't got whole. $1 tag, $2 title, $3 notes, the rest the files.
publish_release() {
    local tag=$1 title=$2 notes=$3 file have
    shift 3
    have=$(assets_of "$tag")
    if ! gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
        gh release create "$tag" --repo "$repo" --title "$title" --notes "$notes" --latest=false >/dev/null
    fi
    for file in "$@"; do
        if grep -qxF "${file##*/} $(stat -c %s "$file")" <<<"$have"; then
            continue
        fi
        echo "  uploading ${file##*/} ($(du -h "$file" | cut -f1))"
        gh release upload "$tag" --repo "$repo" --clobber "$file" >/dev/null
    done
}

# Whether a release has all these files, whole: then nothing's staged for it.
complete() {
    local tag=$1 have entry
    shift
    have=$(assets_of "$tag")
    [ -n "$have" ] || return 1
    for entry in "$@"; do
        grep -qxF "$entry" <<<"$have" || return 1
    done
}

# JSON for files as published: [{"name", "url", "size", "sha256"}].
files_json() {
    local tag=$1
    shift
    python3 -I - "$repo" "$tag" "$@" <<'PYTHON'
import hashlib, json, os, sys
repo, tag, paths = sys.argv[1], sys.argv[2], sys.argv[3:]
out = []
for path in paths:
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            digest.update(block)
    name = os.path.basename(path)
    out.append({"name": name, "url": f"https://github.com/{repo}/releases/download/{tag}/{name}",
                "size": os.path.getsize(path), "sha256": digest.hexdigest()})
print(json.dumps(out))
PYTHON
}

# The files a source list names, relative to $sources: each source
# package's .dsc and the files it lists, and each file.
source_files() {
    local list=$1 kind rest source version dsc pool
    while read -r kind rest; do
        case $kind in
        ubuntu | debian)
            read -r source version <<<"$rest"
            pool=pool/$kind
            dsc=$pool/${source}_${version#*:}.dsc
            [ -f "$sources/$dsc" ] || { echo "no $dsc: run collect-sources.sh" >&2; return 1; }
            echo "$dsc"
            awk '/^Checksums-Sha256:/ { inside = 1; next } /^[^ ]/ { inside = 0 } inside && NF == 3 { print $3 }' \
                "$sources/$dsc" | sed "s|^|$pool/|"
            ;;
        file)
            echo "$rest"
            ;;
        esac
    done <"$list"
}

# A source list's files, as one tar (in name order, its times fixed, so the
# same list makes the same tar), split for GitHub: $2-source.tar.NN in $3.
source_tar() {
    local list=$1 name=$2 into=$3 names
    names=$into/$name-files
    {
        echo "lists/${list##*/}"
        source_files "$list"
    } | LC_ALL=C sort -u >"$names"
    tar -C "$sources" --sort=name --owner=0 --group=0 --numeric-owner --mtime='2000-01-01 00:00Z' \
        --transform="s|^|$name-source/|" -cf - -T "$names" | split -b "$part_size" -d -a 2 - "$into/$name-source.tar."
    rm -f "$names"
}

rm -rf "$staging"
mkdir -p "$staging"
trap 'rm -rf "$staging"' EXIT
manifest_layers=$staging/layers.jsonl
: >"$manifest_layers"

parent_of() {
    if [ -f "$here/layers/$1/parent" ]; then
        cat "$here/layers/$1/parent"
    fi
}

# -- The layers.

echo "Publishing the layers to $repo..."
while read -r name version parts; do
    case $name in '' | '#'*) continue ;; esac
    tag=layer-$name-$version
    list=$lists/$name-$version.list
    [ -f "$list" ] || { echo "no source list for $name $version: run collect-sources.sh after the build" >&2; exit 1; }
    layer_files=()
    for ((i = 0; i < parts; i++)); do
        layer_files+=("$bundle/$name-x86_64.tar.zst.$(printf '%02d' "$i")")
    done
    dir=$staging/$name
    mkdir -p "$dir"
    source_tar "$list" "$name" "$dir"
    files=("${layer_files[@]}" "$dir/$name-source.tar."*)
    entries=()
    for file in "${files[@]}"; do
        entries+=("${file##*/} $(stat -c %s "$file")")
    done
    if complete "$tag" "${entries[@]}"; then
        echo "  $name $version: published already"
    else
        echo "  $name $version:"
        publish_release "$tag" "$name layer $version" \
            "The $name layer of Nexus Terminal's desktops, and its source (${name}-source.tar.*: the source packages and files lists/$name-$version.list names). Parent: $(parent_of "$name" || true)." \
            "${files[@]}"
    fi
    python3 -I - "$name" "$version" "$(parent_of "$name")" \
        "$(files_json "$tag" "${layer_files[@]}")" "$(files_json "$tag" "$dir/$name-source.tar."*)" >>"$manifest_layers" <<'PYTHON'
import json, sys
name, version, parent, parts, source = sys.argv[1:6]
print(json.dumps({"name": name, "version": version, "parent": parent or None,
                  "parts": json.loads(parts), "source": json.loads(source)}))
PYTHON
    rm -rf "$dir"
done <"$bundle/layers.txt"

# -- BusyBox and zstd.

echo "Publishing the tools..."
dir=$staging/tools
mkdir -p "$dir"
cp "$bundle/busybox-x86_64" "$bundle/zstd-x86_64" "$dir/"
source_tar "$lists/tools.list" tools "$dir"
tools_hash=$(cat "$dir"/* | sha256sum | cut -c1-16)
tools_tag=tools-$tools_hash
tools_files=("$dir/busybox-x86_64" "$dir/zstd-x86_64" "$dir/tools-source.tar."*)
publish_release "$tools_tag" "Tools $tools_hash" \
    "BusyBox and zstd for the desktops' distribution, and their source (tools-source.tar.*)." "${tools_files[@]}"
tools_json=$(python3 -I -c 'import json, sys; files = json.loads(sys.argv[1]); print(json.dumps({"busybox": files[0], "zstd": files[1], "source": files[2:]}))' \
    "$(files_json "$tools_tag" "${tools_files[@]}")")

# -- The boot splashes.

echo "Publishing the boot splashes..."
dir=$staging/splashes
mkdir -p "$dir"
cp "$bundle"/splash-*.txt "$dir/"
[ -f "$lists/splashes.list" ] && cp "$lists/splashes.list" "$dir/"
splashes_hash=$(cd "$dir" && LC_ALL=C ls | xargs cat | sha256sum | cut -c1-16)
splashes_tag=splashes-$splashes_hash
splash_files=()
while IFS= read -r file; do
    splash_files+=("$dir/$file")
done < <(cd "$dir" && LC_ALL=C ls)
publish_release "$splashes_tag" "Boot splashes $splashes_hash" \
    "The boot splashes Terminal shows while a distribution's desktop starts. splashes.list names the packages each one's pictures came from." \
    "${splash_files[@]}"
splashes_json=$(files_json "$splashes_tag" "${splash_files[@]}")

# -- The manifest, signed.

manifest=$staging/manifest.json
python3 -I - "$format" "$manifest_layers" "$tools_json" "$splashes_json" >"$manifest" <<'PYTHON'
import json, sys
fmt, layers_path, tools, splashes = sys.argv[1:5]
with open(layers_path) as f:
    layers = [json.loads(line) for line in f if line.strip()]
print(json.dumps({"format": int(fmt), "layers": layers, "tools": json.loads(tools),
                  "splashes": json.loads(splashes)}, indent=1, sort_keys=True))
PYTHON
manifest_tag=desktops-$(date -u +%Y%m%d)-$(sha256sum "$manifest" | cut -c1-12)
sign "$manifest"
echo "Publishing the manifest ($manifest_tag)..."
publish_release "$manifest_tag" "Desktops $manifest_tag" \
    "What Terminal downloads for desktop format $format: manifest.json names every file, with its size and SHA-256, and manifest.json.sig is its signature." \
    "$manifest" "$manifest.sig"

# -- The pointer, compat.json: this format's entry moved to the manifest,
# the others' kept.

compat=$staging/compat.json
old=$staging/compat-old.json
if ! gh release download compat --repo "$repo" --pattern compat.json --output "$old" >/dev/null 2>&1; then
    echo '{}' >"$old"
fi
python3 -I - "$old" "$format" "$(url_of "$manifest_tag" manifest.json)" >"$compat" <<'PYTHON'
import json, sys
old, fmt, url = sys.argv[1:4]
try:
    with open(old) as f:
        data = json.load(f)
except ValueError:
    data = {}
formats = data.get("formats", {})
formats[fmt] = url
print(json.dumps({"formats": formats}, indent=1, sort_keys=True))
PYTHON
sign "$compat"
echo "Pointing desktop format $format at it..."
if ! gh release view compat --repo "$repo" >/dev/null 2>&1; then
    gh release create compat --repo "$repo" --title "Which desktops each Terminal uses" \
        --notes "compat.json: for each desktop format, the manifest Terminal downloads. compat.json.sig is its signature." \
        --latest=false >/dev/null
fi
gh release upload compat --repo "$repo" --clobber "$compat" "$compat.sig" >/dev/null

echo ""
echo "Done: $(url_of compat compat.json)"
echo "  -> $(url_of "$manifest_tag" manifest.json)"
echo "Terminal's public key (BCRYPT_ECCPUBLIC_BLOB, base64), also in ${key%.pem}.public:"
echo "  $public"
