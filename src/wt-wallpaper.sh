#!/bin/sh
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# Fetches a distribution's wallpaper, the first time its desktop starts, into
# /usr/share/backgrounds/wt (kept between versions; see namespace_setup in
# WslEnhancedSession.cpp). Wallpapers carry their distributions' trademarks,
# so they're never shipped. Only a file whose hash looks.list pins is kept,
# named <look>-<hash>, so that a new one in looks.list replaces it.
# A URL ending in "#<file>" names a package (.deb, or .rpm), whose hash looks.list
# pins, and the file in it to take; "#<file>|<file>" names a second, for dark
# mode (<look>-<hash>-dark). A file that's a GNOME slideshow (.xml: Rocky's
# and Oracle Linux's change with the time of day) comes with the pictures it
# names, in <look>-<hash>-files. Then the wallpapers the distribution offers in
# its settings (wallpapers.list): see collections below. Arguments: the look,
# looks.list's first column, and the release (VERSION_ID). Runs as root.
look=$1 release=${2:-}
dir=/usr/share/backgrounds/wt

# A package fetched once, kept by its hash until this script ends: Ubuntu's
# wallpaper and its settings' collection are the same package, which was
# downloaded twice.
fetched() {
    [ -f "$dir/.pkg-$1" ]
}

remember() {
    ln -f "$2" "$dir/.pkg-$1" 2>/dev/null || cp -f "$2" "$dir/.pkg-$1" 2>/dev/null || :
}

# The wallpapers in wallpapers.list for this look and release, all in one
# folder, files/, as they are in Ubuntu's /usr/share/backgrounds (one
# package's links can point at another's files), with each package's
# gnome-background-properties list (where the settings find them) in share/,
# pointed there. collections/<hash> lists each package's files, so that ones
# no longer listed can go.
collections() {
    # A release's lines are its own (9.7) or its major release's (9), as
    # in looks.list; its look is "almalinux-9" or "almalinux-9.7".
    major=${release%%.*}
    base=${look%"-$release"}
    base=${base%"-$major"}
    keep=
    # shellcheck disable=SC2046
    set -- $(awk -v id="$base" -v release="$release" -v major="$major" \
        '$1 == id && ($2 == "*" || $2 == release || $2 == major) { print $3, $4 }' /usr/share/wt-desktop/wallpapers.list)
    while [ $# -ge 2 ]; do
        url=$1 sha=$2
        shift 2
        # "-": the package is the one looks.list takes the wallpaper from,
        # and its hash is pinned there.
        if [ "$sha" = - ]; then
            sha=$(awk -v url="$url" '{ split($4, at, "#") } at[1] == url && $5 != "-" { print $5; exit }' /usr/share/wt-desktop/looks.list)
            [ -n "$sha" ] || continue
        fi
        key=$(printf '%.8s' "$sha")
        keep="$keep $key"
        [ ! -e "$dir/collections/$key" ] || continue

        part=$dir/.collection-$key
        rm -rf "$part" "$part.d"
        if { { fetched "$sha" && cp -f "$dir/.pkg-$sha" "$part"; } ||
            curl -fsSL --proto =https --max-time 900 --max-filesize 200000000 -o "$part" "$url"; } &&
            printf '%s  %s\n' "$sha" "$part" | sha256sum -c --status &&
            mkdir -p "$part.d" &&
            case $url in
            *.rpm) bsdtar -xf "$part" -C "$part.d" ;;
            *) dpkg-deb --fsys-tarfile "$part" | tar -xf - -C "$part.d" ./usr/share/backgrounds ./usr/share/gnome-background-properties ;;
            esac; then
            mkdir -p "$dir/files" "$dir/collections" "$dir/share/gnome-background-properties" "$part.d/usr/share/backgrounds"
            # SUSE's are in /usr/share/wallpapers: in with the rest.
            if [ -d "$part.d/usr/share/wallpapers" ]; then
                cp -a "$part.d/usr/share/wallpapers/." "$part.d/usr/share/backgrounds/"
                find "$part.d/usr/share/backgrounds" "$part.d/usr/share/gnome-background-properties" -name '*.xml' \
                    -exec sed -i 's|/usr/share/wallpapers/|/usr/share/backgrounds/|g' {} + 2>/dev/null
            fi
            find "$part.d/usr/share/backgrounds" -name '*.xml' -exec sed -i "s|/usr/share/backgrounds/|$dir/files/|g" {} +
            (cd "$part.d/usr/share/backgrounds" && find . ! -type d) | sed 's|^\./||' >"$part.files"
            cp -a "$part.d/usr/share/backgrounds/." "$dir/files/"
            for list in "$part.d"/usr/share/gnome-background-properties/*.xml; do
                [ -f "$list" ] || continue
                sed "s|/usr/share/backgrounds/|$dir/files/|g" "$list" \
                    >"$dir/share/gnome-background-properties/$key-${list##*/}"
            done
            chmod -R a+rX "$dir/files" "$dir/share"
            mv "$part.files" "$dir/collections/$key"
        fi
        rm -rf "$part" "$part.d" "$part.files"
    done

    for old in "$dir"/collections/*; do
        [ -f "$old" ] || continue
        case " $keep " in *" ${old##*/} "*) continue ;; esac
        while IFS= read -r file; do
            rm -f "$dir/files/$file"
        done <"$old"
        rm -f "$old" "$dir/share/gnome-background-properties/${old##*/}-"*
    done
}

# The look's own wallpaper.
default() {
    # shellcheck disable=SC2046
    set -- $(awk -v id="$look" '$1 == id { print $4, $5; exit }' /usr/share/wt-desktop/looks.list)
    url=${1:--} sha=${2:--}
    [ "$url" != - ] && [ "$sha" != - ] || return 0
    key=$look-$(printf '%.8s' "$sha")
    for file in "$dir/$key".*; do
        [ -f "$file" ] && return 0
    done

    members=
    case $url in
    *'#'*)
        members=${url#*#}
        url=${url%%#*}
        ;;
    esac

    part=$dir/.$look.part
    # Expanded now: collections() reuses $part for its own.
    trap "rm -rf '$part' '$part.d' '$dir'/.pkg-*" EXIT
    curl -fsSL --proto =https --max-time 600 --max-filesize 200000000 -o "$part" "$url" || return 1
    printf '%s  %s\n' "$sha" "$part" | sha256sum -c --status || return 1
    [ -z "$members" ] || remember "$sha" "$part"

    # Puts slideshow $2, from the package unpacked in $1, in place as
    # <key>.xml, with the pictures it names (by their paths in
    # /usr/share/backgrounds, which can share a name: Rocky 8's) in
    # <key>-files. The pictures first: the XML's arrival is what the session
    # waits for.
    slideshow() {
        files=$dir/$key-files
        rm -rf "$files" && mkdir -p "$files" || return 1
        for used in $(grep -o '/usr/share/backgrounds/[^<[:space:]]*' "$1/$2" | sort -u); do
            name=${used#/usr/share/backgrounds/}
            case $name in */*) mkdir -p "$files/${name%/*}" || return 1 ;; esac
            cp -L "$1$used" "$files/$name" || return 1
        done
        chmod -R a+rX "$files"
        sed "s|/usr/share/backgrounds/|$files/|g" "$1/$2" >"$1/$2.wt" &&
            chmod 644 "$1/$2.wt" && mv -f "$1/$2.wt" "$dir/$key.xml"
    }

    # Puts file $1 in place as $2 (no extension), as PNG if it's JPEG XL (Fedora's),
    # which the desktops can't all show.
    keep() {
        case $1 in
        *.jxl)
            djxl "$1" "$1.png" >/dev/null 2>&1 || return 1
            set -- "$1.png" "$2"
            ;;
        esac
        chmod 644 "$1"
        mv -f "$1" "$2.${1##*.}"
    }

    if [ -n "$members" ] && [ "${members%.xml}" != "$members" ]; then
        mkdir -p "$part.d"
        case $url in
        *.rpm) bsdtar -xf "$part" -C "$part.d" || return 1 ;;
        *) dpkg-deb -x "$part" "$part.d" || return 1 ;;
        esac
        slideshow "$part.d" "$members" || return 1
    elif [ -n "$members" ]; then
        mkdir -p "$part.d"
        light=${members%%|*}
        dark=
        case $members in *'|'*) dark=${members#*|} ;; esac
        case $url in
        *.rpm) bsdtar -xf "$part" -C "$part.d" "./$light" ${dark:+"./$dark"} || return 1 ;;
        *) dpkg-deb --fsys-tarfile "$part" | tar -xf - -C "$part.d" "./$light" ${dark:+"./$dark"} || return 1 ;;
        esac
        # Dark first: the light one's arrival is what the session waits for.
        if [ -n "$dark" ]; then
            keep "$part.d/$dark" "$dir/$key-dark" || return 1
        fi
        keep "$part.d/$light" "$dir/$key" || return 1
    else
        mv -f "$part" "$part.${url##*.}"
        keep "$part.${url##*.}" "$dir/$key" || return 1
    fi

    # Earlier ones of this look (and only of this look: another's name can start
    # with this one's).
    hash8='[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]'
    for file in "$dir/$look"-*; do
        # shellcheck disable=SC2295
        case $file in
        "$dir/$key".* | "$dir/$key"-dark.* | "$dir/$key"-files) ;;
        "$dir/$look"-$hash8.* | "$dir/$look"-$hash8-dark.* | "$dir/$look"-$hash8-files) rm -rf "$file" ;;
        esac
    done
}

mkdir -p "$dir"
trap 'rm -f "$dir"/.pkg-*' EXIT
default
collections
