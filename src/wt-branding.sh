#!/bin/sh
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# Nexus Terminal: the distribution's own look, from its own packages. Asks the
# distribution's package manager (apt, dnf, yum or zypper, run in /host with
# caches of its own, so the distribution itself is left as it was) what its
# GNOME desktop would install, downloads only the branding among it (its
# wallpapers, its GNOME settings and their defaults), never installing
# anything, and takes from that:
#
#   wallpaper.<ext>, wallpaper-dark.<ext>  its wallpaper (or wallpaper.xml, a
#                                          slideshow, with files/)
#   share/gnome-background-properties/     the wallpapers its Settings offer
#   settings                               "<schema> <key> <value>" lines: its
#                                          dock (favorite-apps), colours and
#                                          theme, for the session to apply
#
# in /usr/share/backgrounds/wt/branding/<release> (kept between versions;
# <release> is VERSION_ID, or "rolling" for a distribution without a fixed
# one), once per release and again after 60 days, before the desktop starts
# (Terminal waits up to 90 seconds for it). The session (gnome.sh,
# written by Terminal) uses them when they're there. The packages are signed,
# and checked by the package manager that downloads them.
#
# Where that can't be done (a distribution whose repositories need a
# subscription, as SUSE Linux Enterprise's and Red Hat's do, no network, or
# one with none of these package managers) or it finds no wallpaper, it
# hands over to wt-wallpaper, which fetches the one looks.list names, as
# before. A failure is tried again a day later.
#
# Arguments: the look (looks.list's first column) and the release
# (VERSION_ID). Runs as root, in the runtime; written by Terminal
# (install_desktop_control in WslEnhancedSession.cpp) at every start. What it
# did is in /var/lib/wt-enhanced-session/branding.log (the stack's state
# folder). Keep it the same as res/enhanced-session/src/wt-branding.sh.
look=${1:-other} release=${2:-} version=${2:-}
case $release in
'' | *[!0-9.]* | [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]*) release=rolling ;;
esac

dir=/usr/share/backgrounds/wt
base=$dir/branding
out=$base/$release
log=/var/lib/wt-enhanced-session/branding.log
H=/host

fallback() {
    exec /usr/local/bin/wt-wallpaper "$look" "$version"
}

say() {
    printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$log" 2>/dev/null
}

# Whether file $1 is younger than $2 days.
younger() {
    [ -e "$1" ] && [ $(($(date +%s) - $(stat -c %Y "$1" 2>/dev/null || echo 0))) -lt $(($2 * 86400)) ]
}

has_wallpaper() {
    for file in "$1"/wallpaper.*; do
        [ -f "$file" ] && return 0
    done
    return 1
}

mkdir -p "$base" "${log%/*}" 2>/dev/null
: >>"$log" 2>/dev/null && chmod 600 "$log" 2>/dev/null

# What it fetches, by version: a fetch by an earlier version of this is done
# again (Debian's theme wasn't followed before 2; AlmaLinux 9's GNOME group
# wasn't found before 4; icon themes weren't taken before 5; a repository
# dnf couldn't use failed the whole fetch before 6).
format=6

# Done, and not due again: the wallpaper's here, or the bundled one's wanted.
if [ "$(cat "$out/done" 2>/dev/null)" = "$format" ] && younger "$out/done" 60; then
    has_wallpaper "$out" && exit 0
    fallback
fi
# Failed lately: the bundled look, without trying again yet.
if [ "$(cat "$base/failed-$release" 2>/dev/null)" = "$format" ] && younger "$base/failed-$release" 1; then
    fallback
fi

# One at a time per distribution (a second window of it starts the same).
if ! mkdir "$base/.lock" 2>/dev/null; then
    if [ $(($(date +%s) - $(stat -c %Y "$base/.lock" 2>/dev/null || echo 0))) -lt 7200 ]; then
        exit 0
    fi
    rm -rf "$base/.lock" && mkdir "$base/.lock" 2>/dev/null || exit 0
fi

# Its work, in the distribution's /var/tmp: T as the runtime sees it, TH as
# the distribution does.
TH=/var/tmp/.wt-branding.$$
T=$H$TH
new=$base/.new-$release
cleanup() {
    rm -rf "$T" "$base/.new-$release" "$base/.lock"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
rm -rf "$T" "$new"
mkdir -p "$T/pkgs" "$T/root" "$T/ctl" "$new" || exit 1

fail() {
    say "$*; using Terminal's bundled look"
    printf '%s\n' "$format" >"$base/failed-$release"
    cleanup
    trap - EXIT
    fallback
}

# The end of what a step printed, in the log, where it found nothing.
show() {
    [ -s "$1" ] && tail -n 15 "$1" | sed 's/^/    /' >>"$log" 2>/dev/null
}

# A command in the distribution, with nothing of the runtime's environment.
in_host() {
    timeout 900 chroot "$H" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LANG=C LC_ALL=C HOME=/root "$@"
}

# shellcheck disable=SC1091
id=$(. "$H/etc/os-release" 2>/dev/null && printf '%s' "${ID:-}")
say "branding for $id $release (look $look)"

# Which of the distribution's packages are branding: its wallpapers, its
# settings and the schemas whose defaults it changes. By name; what isn't
# GNOME's (other desktops, the login screen, the boot) left out.
branding='(^|-)(backgrounds?|wallpapers?|branding|artwork|logos?)(-|$)|^desktop-base$|^ubuntu-settings$|-release-workstation$|-release-identity-|gschema|^gnome-shell(-common)?$|^gsettings-desktop-schemas$|-themes?(-common)?$'
unwanted='plymouth|grub|kde|plasma|xfce|lxqt|lxde|mate|cinnamon|budgie|sddm|lightdm|gdm|-devel$|-doc$|-lang$|-debuginfo|-debugsource|yast|anaconda|firstboot|initial-setup|syslinux|bootloader|icon-theme|cursor-theme|gtk2|-kmod|qt[0-9]?'
pick() {
    grep -E "$branding" | grep -Ev "$unwanted" | sort -u
}

# ── Its package manager ─────────────────────────────────────────────────────

# The table dnf and yum print before a transaction: a package's name, and
# the next line if a long name was wrapped.
dnf_names() {
    awk '
        $2 ~ /^(noarch|x86_64|i686|aarch64|x86_64_v2)$/ { print $1; held = ""; next }
        NF == 1 && held == "" { held = $1; next }
        held != "" && $1 ~ /^(noarch|x86_64|i686|aarch64|x86_64_v2)$/ { print held }
        { held = "" }
    ' | grep -Ev '^(Package|Installing|Upgrading|Transaction|Install|Total|Operation|Dependencies|Weak|Group|Environment)'
}

# Downloads packages $@ (never installs them) into pkgs/, with the
# distribution's package manager, as found below.
download() {
    # shellcheck disable=SC2086,SC2016
    case $manager in
    apt)
        in_host sh -c 'cd "$1" && shift && exec apt-get "$@"' sh "$TH/pkgs" $apt_opts -qq download "$@" >"$T/dl" 2>&1
        ;;
    dnf5)
        in_host dnf $opts download --destdir="$TH/pkgs" "$@" >"$T/dl" 2>&1
        ;;
    dnf | yum)
        if ! { [ "$manager" = dnf ] && in_host dnf $opts download --destdir="$TH/pkgs" "$@" >"$T/dl" 2>&1; }; then
            # Without dnf's download plugin (or with yum): its install, only
            # downloading. What's installed already is read from the
            # distribution.
            in_host "$manager" $opts -y install --downloadonly --downloaddir="$TH/pkgs" "$@" >"$T/dl" 2>&1
        fi
        ;;
    zypper)
        in_host zypper $zo download "$@" >"$T/dl" 2>&1
        status=$?
        find "$T/cache" -name '*.rpm' -exec mv -f {} "$T/pkgs/" \; 2>/dev/null
        return $status
        ;;
    esac || { show "$T/dl"; say "$manager: some downloads failed"; }
}

if in_host sh -c 'command -v apt-get' >/dev/null 2>&1; then
    manager=apt
    mkdir -p "$T/lists/partial" "$T/cache/archives/partial"
    apt_opts="-o Dir::State::Lists=$TH/lists -o Dir::Cache=$TH/cache -o Debug::NoLocking=1 -o Acquire::Languages=none -o APT::Sandbox::User=root"
    # shellcheck disable=SC2086
    in_host apt-get $apt_opts -qq update >"$T/dl" 2>&1 || { show "$T/dl"; fail "apt-get update failed"; }
    packages=
    for meta in kali-desktop-gnome ubuntu-desktop-minimal ubuntu-desktop task-gnome-desktop gnome-core gnome; do
        # shellcheck disable=SC2086
        in_host apt-get $apt_opts -s install "$meta" >"$T/dry" 2>&1
        packages=$(awk '$1 == "Inst" { print $2 }' "$T/dry")
        if [ -n "$packages" ]; then
            say "apt: $meta"
            break
        fi
    done
    [ -n "$packages" ] || { show "$T/dry"; fail "apt: no GNOME desktop in its repositories"; }
    wanted=$(printf '%s\n' "$packages" | pick)
    [ -n "$wanted" ] || fail "apt: no branding among what its GNOME desktop installs"
    say "apt: downloading $(printf '%s\n' "$wanted" | tr '\n' ' ')"
    # shellcheck disable=SC2086
    download $wanted
elif in_host sh -c 'command -v dnf || command -v yum' >/dev/null 2>&1; then
    pm=$(in_host sh -c 'command -v dnf || command -v yum' 2>/dev/null)
    pm=${pm##*/}
    manager=$pm
    # A repository it can't use (unreachable, or failing its own signature
    # check, as RLCPlus's ciq-depot-client does) skipped, not the whole
    # fetch failed; what's taken is still checked against its signatures.
    if [ "$pm" = dnf ] && in_host dnf --version 2>/dev/null | grep -qi dnf5; then
        opts="--setopt=system_cachedir=$TH/cache --setopt=cachedir=$TH/cache --setopt=skip_if_unavailable=True"
        manager=dnf5
    else
        opts="--setopt=cachedir=$TH/cache --setopt=skip_if_unavailable=True"
    fi
    # The groups a GNOME desktop may be, in turn, until one is a whole
    # desktop (100 packages or more: an environment, or GNOME's group), or
    # else the one that installs the most; not a group of a few that some
    # releases also have (AlmaLinux 9's workstation-product, only GNOME's
    # settings). Each try is slow on yum (20 seconds and more).
    packages='' most=0
    for group in '@^workstation-product-environment' '@^graphical-server-environment' '@gnome-desktop' '@workstation-product' '@GNOME'; do
        # shellcheck disable=SC2086
        in_host "$pm" $opts --assumeno --setopt=install_weak_deps=True install "$group" >"$T/dry.try" 2>&1
        found=$(dnf_names <"$T/dry.try")
        count=$(printf '%s\n' "$found" | grep -c .)
        if [ "$count" -gt "$most" ]; then
            packages=$found most=$count chosen=$group
            cp "$T/dry.try" "$T/dry"
            [ "$count" -lt 100 ] || break
        elif [ ! -s "$T/dry" ]; then
            cp "$T/dry.try" "$T/dry"
        fi
    done
    [ -z "$packages" ] || say "$pm: $chosen ($most packages)"
    [ -n "$packages" ] || { show "$T/dry"; fail "$pm: no GNOME desktop in its repositories"; }
    wanted=$(printf '%s\n' "$packages" | pick)
    [ -n "$wanted" ] || fail "$pm: no branding among what its GNOME desktop installs"
    say "$pm: downloading $(printf '%s\n' "$wanted" | tr '\n' ' ')"
    # shellcheck disable=SC2086
    download $wanted
elif in_host sh -c 'command -v zypper' >/dev/null 2>&1; then
    manager=zypper
    zo="--non-interactive --cache-dir $TH/cache"
    # shellcheck disable=SC2086
    in_host zypper $zo refresh >"$T/dry" 2>&1 ||
        { show "$T/dry"; fail "zypper refresh failed (a SUSE Linux Enterprise without a registration has no repositories)"; }
    say "zypper: repositories refreshed"
    packages=
    for pattern in gnome gnome_basic gnome_x11; do
        # shellcheck disable=SC2086
        # Where its GNOME clashes with what the distribution has, zypper
        # would ask what to do: its own choice instead. Only a dry run.
        in_host zypper $zo install --dry-run --force-resolution -t pattern "$pattern" >"$T/dry" 2>&1
        packages=$(awk '
            /NEW packages? (is|are) going to be installed/ { on = 1; next }
            on && /^[ \t]*$/ { on = 0 }
            on { for (i = 1; i <= NF; i++) print $i }' "$T/dry")
        if [ -n "$packages" ]; then
            say "zypper: pattern $pattern"
            break
        fi
    done
    [ -n "$packages" ] || { show "$T/dry"; fail "zypper: no GNOME pattern in its repositories"; }
    wanted=$(printf '%s\n' "$packages" | pick)
    [ -n "$wanted" ] || fail "zypper: no branding among what its GNOME pattern installs"
    say "zypper: downloading $(printf '%s\n' "$wanted" | tr '\n' ' ')"
    # shellcheck disable=SC2086
    download $wanted
else
    fail "no apt, dnf, yum or zypper in the distribution"
fi

# ── Unpacked, never installed ───────────────────────────────────────────────

# What's in pkgs/ (and not unpacked yet), into root/; each package's
# install scripts into ctl/.
count=0
unpack() {
    mkdir -p "$T/unpacked"
    for package in "$T"/pkgs/*.deb "$T"/pkgs/*.rpm; do
        [ -f "$package" ] || continue
        name=${package##*/}
        case $package in
        *.deb)
            dpkg-deb -x "$package" "$T/root" 2>>"$log" || { say "couldn't unpack $name"; continue; }
            mkdir -p "$T/ctl/$name" && dpkg-deb -e "$package" "$T/ctl/$name" 2>/dev/null
            ;;
        *.rpm)
            bsdtar -xf "$package" -C "$T/root" 2>>"$log" || { say "couldn't unpack $name"; continue; }
            ;;
        esac
        mv -f "$package" "$T/unpacked/"
        count=$((count + 1))
    done
    chmod -R u+rwX "$T/root" 2>/dev/null
}
unpack
say "unpacked $count packages"
[ "$count" -gt 0 ] || fail "nothing was downloaded"

# Debian's packages choose between their files with update-alternatives, as
# they're installed (desktop-base its theme, and with it the wallpaper):
# what each package's postinst would choose, the highest priority, as
# "<link> <path>" lines. Shell variables set plainly in the script are
# followed; a choice made in a loop isn't.
cat "$T"/ctl/*/postinst 2>/dev/null | awk '
    # Variables in word w, from vars (and a loop'"'"'s, which come first).
    function expand(w,   v, guard) {
        for (v in vars) {
            gsub("\\$\\{" v "\\}", vars[v], w)
            guard = 0
            while (guard++ < 20 && match(w, "\\$" v "([^A-Za-z0-9_]|$)"))
                w = substr(w, 1, RSTART - 1) vars[v] substr(w, RSTART + 1 + length(v))
        }
        return w
    }
    # An update-alternatives --install line: its choice, if it wins.
    function install(line,   n, w, i, link, group, path, prio, slaves) {
        n = split(line, w, /[ \t]+/)
        for (i = 1; i <= n; i++) w[i] = expand(w[i])
        slaves = ""; link = ""; path = ""
        for (i = 1; i <= n; i++) {
            if (w[i] == "--install") { link = w[i + 1]; group = w[i + 2]; path = w[i + 3]; prio = w[i + 4] + 0 }
            if (w[i] == "--slave") slaves = slaves " " w[i + 1] "=" w[i + 3]
        }
        if (link ~ /\$/ || path ~ /\$/ || link == "" || path == "") return
        if (!(group in best) || prio > best[group]) { best[group] = prio; master[group] = link " " path; slave[group] = slaves }
    }
    # Lines continued with a backslash, joined; quotes off.
    { line = held $0; if (sub(/\\[ \t]*$/, "", line)) { held = line " "; next } held = "" }
    { gsub(/"/, "", line); gsub(/\047/, "", line) }
    # A here-document being read: the data of the loop before it.
    heredoc != "" {
        if (line ~ "^[ \t]*" heredoc "[ \t]*$") { heredoc = ""; next }
        if (line ~ /^[ \t]*$/) next
        nf = split(line, field, /[ \t]+/)
        start = (field[1] == "") ? 2 : 1
        for (i = 1; i <= nloopvars; i++) {
            value = field[start + i - 1]
            if (i == nloopvars) for (j = start + i; j <= nf; j++) value = value " " field[j]
            vars[loopvar[i]] = value
        }
        for (i = 1; i <= nbody; i++) if (index(body[i], "--install")) install(body[i])
        next
    }
    # "while read a b; do ... done << EOF": the body kept for each line of
    # the here-document; "for a in x y; do ... done": for each word.
    line ~ /^[ \t]*while[ \t]+read[ \t]/ {
        spec = line; sub(/^[ \t]*while[ \t]+read[ \t]+/, "", spec); sub(/[ \t]*;.*/, "", spec)
        nloopvars = split(spec, loopvar, /[ \t]+/); inloop = "while"; nbody = 0
        next
    }
    line ~ /^[ \t]*for[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]+in[ \t]/ {
        spec = line; sub(/^[ \t]*for[ \t]+/, "", spec)
        forvar = spec; sub(/[ \t].*/, "", forvar)
        sub(/^[A-Za-z0-9_]+[ \t]+in[ \t]+/, "", spec); sub(/[ \t]*;.*/, "", spec)
        nforwords = split(spec, forword, /[ \t]+/); inloop = "for"; nbody = 0
        next
    }
    inloop != "" && line ~ /^[ \t]*done/ {
        if (inloop == "while" && match(line, /<<-?[ \t]*[A-Za-z_]+/)) {
            heredoc = substr(line, RSTART, RLENGTH); sub(/^<<-?[ \t]*/, "", heredoc)
        } else if (inloop == "for") {
            for (k = 1; k <= nforwords; k++) {
                vars[forvar] = forword[k]
                for (i = 1; i <= nbody; i++) if (index(body[i], "--install")) install(body[i])
            }
        }
        inloop = ""
        next
    }
    inloop != "" { body[++nbody] = line; next }
    line ~ /^[ \t]*[A-Za-z_][A-Za-z0-9_]*=[^ \t;]*[ \t]*$/ {
        name = line; sub(/^[ \t]*/, "", name); value = name
        sub(/=.*/, "", name); sub(/^[^=]*=/, "", value); sub(/[ \t]*$/, "", value)
        vars[name] = value
        next
    }
    index(line, "--install") { install(line) }
    END {
        for (g in best) {
            print master[g]
            n = split(slave[g], s, " ")
            for (i = 1; i <= n; i++) { split(s[i], ls, "="); if (ls[1] !~ /\$/ && ls[2] !~ /\$/) print ls[1], ls[2] }
        }
    }' >"$T/alternatives"
[ -s "$T/alternatives" ] && say "alternatives: $(tr '\n' ';' <"$T/alternatives")"

# Path $1, as the packages (or else the distribution) have it, followed
# through links and alternatives within them: the runtime's path of the file.
resolve() {
    rest=${1#/} cur='' hops=0
    while [ -n "$rest" ]; do
        part=${rest%%/*}
        case $rest in */*) rest=${rest#*/} ;; *) rest= ;; esac
        case $part in
        '' | .) continue ;;
        ..) cur=${cur%/*}; continue ;;
        esac
        next=$cur/$part
        target=$(awk -v l="$next" '$1 == l { print $2; exit }' "$T/alternatives")
        if [ -z "$target" ]; then
            for root in "$T/root" "$H"; do
                if [ -L "$root$next" ]; then
                    target=$(readlink "$root$next")
                    case $target in /*) ;; *) target=$cur/$target ;; esac
                    break
                elif [ -e "$root$next" ]; then
                    break
                fi
            done
        fi
        if [ -n "$target" ]; then
            hops=$((hops + 1))
            [ "$hops" -le 40 ] || return 1
            target=${target#/}
            rest=$target${rest:+/$rest}
            cur=
            continue
        fi
        cur=$next
    done
    for root in "$T/root" "$H"; do
        if [ -f "$root$cur" ]; then
            printf '%s\n' "$root$cur"
            return 0
        fi
    done
    return 1
}

# ── Its GNOME settings ──────────────────────────────────────────────────────

# The keys that make its look, from its schemas' defaults (gnome-shell's
# dock, as the distribution patched it), then its overrides, as GLib reads
# them: by file name, the later winning, a desktop's own ([schema:ubuntu])
# over all. "<rank> <schema> <key> <value>", tab-separated.
# The keys that are taken, as "<schema> <key>".
keys=' org.gnome.desktop.background:picture-uri org.gnome.desktop.background:picture-uri-dark org.gnome.desktop.background:picture-options org.gnome.desktop.background:primary-color org.gnome.desktop.background:secondary-color org.gnome.desktop.background:color-shading-type org.gnome.desktop.interface:color-scheme org.gnome.desktop.interface:accent-color org.gnome.desktop.interface:icon-theme org.gnome.desktop.interface:cursor-theme org.gnome.shell:favorite-apps '
schemas=$T/root/usr/share/glib-2.0/schemas
{
    for xml in "$schemas"/*.gschema.xml; do
        [ -f "$xml" ] || continue
        awk '
            /<schema[ \t]/ { schema = ""; if (match($0, /id="[^"]*"/)) schema = substr($0, RSTART + 4, RLENGTH - 5) }
            /<key[ \t]/ { key = ""; collecting = 0; if (match($0, /name="[^"]*"/)) key = substr($0, RSTART + 6, RLENGTH - 7) }
            {
                if (key != "" && !collecting && $0 ~ /<default/) {
                    text = $0; sub(/.*<default[^>]*>/, "", text); collecting = 1
                } else if (collecting) {
                    text = text " " $0
                }
                if (collecting && text ~ /<\/default>/) {
                    sub(/<\/default>.*/, "", text); gsub(/[ \t]+/, " ", text); sub(/^ /, "", text); sub(/ $/, "", text)
                    gsub(/&apos;/, "\047", text); gsub(/&quot;/, "\"", text); gsub(/&lt;/, "<", text); gsub(/&gt;/, ">", text); gsub(/&amp;/, "\\&", text)
                    # Of the defaults, only those a distribution changes in its
                    # schemas: the rest are the runtime'"'"'s too.
                    if (schema "\t" key ~ /^(org\.gnome\.shell\tfavorite-apps|org\.gnome\.desktop\.background\tpicture-uri(-dark)?)$/)
                        print "0000\t" schema "\t" key "\t" text
                    collecting = 0; key = ""
                }
            }
            /<\/key>/ { key = ""; collecting = 0 }' "$xml"
    done
    # The distribution's own overrides (an installed package's), then the
    # packages': the same file name, the package's.
    { ls "$H/usr/share/glib-2.0/schemas"/*.gschema.override "$schemas"/*.gschema.override 2>/dev/null; } |
        awk -F/ '{ files[$NF] = $0 } END { for (f in files) print f "\t" files[f] }' | sort | cut -f2 |
        awk '{ n++; printf "%04d\t%s\n", n, $0 }' | while IFS="$(printf '\t')" read -r order file; do
            awk -v order="$order" '
                /^[ \t]*\[/ {
                    schema = $0; gsub(/^[ \t]*\[|\][ \t]*$/, "", schema)
                    own = index(schema, ":") ? 5000 : 0
                    sub(/:.*/, "", schema)
                    next
                }
                /^[ \t]*(#|$)/ { next }
                index($0, "=") {
                    key = $0; sub(/=.*/, "", key); gsub(/[ \t]/, "", key)
                    value = $0; sub(/^[^=]*=[ \t]*/, "", value); sub(/[ \t]*$/, "", value)
                    printf "%04d\t%s\t%s\t%s\n", order + own, schema, key, value
                }' "$file"
        done
} | awk -F'\t' -v keys="$keys" 'index(keys, " " $2 ":" $3 " ")' | sort -s -t "$(printf '\t')" -k1,1n |
    awk -F'\t' '{ k = $2 "\t" $3; if (!(k in v)) order[++n] = k; v[k] = $4; r[k] = $1 + 0 } END { for (i = 1; i <= n; i++) print order[i] "\t" v[order[i]] "\t" r[order[i]] }' \
        >"$T/keys"

value_of() {
    awk -F'\t' -v s="$1" -v k="$2" '$1 == s && $2 == k { print $3; exit }' "$T/keys"
}

# Where it came from: 0 a schema's default, more an override (later wins).
rank_of() {
    awk -F'\t' -v s="$1" -v k="$2" '$1 == s && $2 == k { print $4; found = 1; exit } END { if (!found) print 0 }' "$T/keys"
}

# A GVariant string's text: quotes off, and a file: URI's path.
unquote() {
    printf '%s\n' "$1" | sed -e "s/^[[:space:]]*['\"]//" -e "s/['\"][[:space:]]*\$//" -e 's|^file://||' -e 's/%20/ /g'
}

# ── Its themes ──────────────────────────────────────────────────────────────

# The icon and cursor themes its settings name that this desktop doesn't
# have: from its packages (one whose name is the theme's, less its variant:
# flat-remix for Flat-Remix-Blue-Dark), with the themes they build on
# (Inherits), into share/icons, which goes in /usr/share/backgrounds/wt/share
# (in the session's XDG_DATA_DIRS). Not its window (GTK) theme: GNOME's own
# apps (libadwaita) don't take one, so it would only change a few older apps,
# and every app looks alike as GNOME's.
mkdir -p "$new/share"
themes=''
for key in icon-theme cursor-theme; do
    name=$(unquote "$(value_of org.gnome.desktop.interface "$key")")
    case $name in '' | */* | .*) continue ;; esac
    [ -d "/usr/share/icons/$name" ] || themes="$themes icons/$name"
done
more=''
for theme in $themes; do
    [ -d "$T/root/usr/share/$theme" ] || [ -d "$H/usr/share/$theme" ] && continue
    stem=$(printf '%s\n' "${theme#*/}" | tr 'A-Z_ ' 'a-z--' |
        sed -E 's/(-(dark|darker|light|lighter|blue|red|green|grey|gray|black|white|yellow|orange|purple|teal|cyan|pink|brown|magenta|violet|nord|solid|legacy))+$//')
    [ "${#stem}" -ge 3 ] || continue
    more="$more $(printf '%s\n' "$packages" | grep -i -F -- "$stem" | grep -Ev 'kde|plasma|qt|-doc$|-devel$|sddm|grub|plymouth|gdm|lightdm' | head -n 3 | tr '\n' ' ')"
done
if [ -n "$(printf '%s' "$more" | tr -d ' ')" ]; then
    say "$manager: downloading the themes it names:$more"
    # shellcheck disable=SC2086
    download $more
    unpack
fi

# Copies icon theme $1 (icons/<name>), and what it builds on, $2 deep; from
# the packages, or else the distribution.
copy_theme() {
    [ -d "/usr/share/$1" ] || [ -d "$new/share/$1" ] && return 0
    from=''
    for root in "$T/root" "$H"; do
        if [ -d "$root/usr/share/$1" ]; then
            from=$root/usr/share/$1
            break
        fi
    done
    [ -n "$from" ] || { say "its theme $1 isn't in its packages"; return 1; }
    mkdir -p "$new/share/${1%/*}" && cp -a "$from" "$new/share/$1" || return 1
    case $1 in
    icons/*)
        if [ "$2" -lt 3 ] && [ -f "$new/share/$1/index.theme" ]; then
            for base_theme in $(sed -n 's/^Inherits=//p' "$new/share/$1/index.theme" | tr ',;' '  '); do
                (copy_theme "icons/$base_theme" $(($2 + 1)))
            done
        fi
        gtk-update-icon-cache -q -f -t "$new/share/$1" 2>/dev/null ||
            gtk4-update-icon-cache -q -f -t "$new/share/$1" 2>/dev/null || :
        ;;
    esac
    say "its theme: $1"
}
for theme in $themes; do
    copy_theme "$theme" 1
done

# ── Wallpapers ──────────────────────────────────────────────────────────────

# Copies the file path $1 (as the distribution has it; $2 the runtime's) into
# files/, as PNG if it's JPEG XL; prints where it is in the folder.
copy_picture() {
    to=files$1
    mkdir -p "$new/${to%/*}" || return 1
    case $1 in
    *.jxl)
        if djxl "$2" "$new/$to.png" >/dev/null 2>&1; then
            printf '%s\n' "$to.png"
            return 0
        fi
        ;;
    esac
    cp -L "$2" "$new/$to" && chmod 644 "$new/$to" && printf '%s\n' "$to"
}

# Writes XML file $2 (the runtime's path of $1, a GNOME slideshow or
# wallpaper list) to $3 in the folder, with every file it names copied into
# files/ and named there instead (where they'll be once the folder is in
# place); in a list, a wallpaper whose pictures aren't anywhere is left out.
# $4: how deep in (a list names slideshows, which name pictures).
copy_xml() {
    : >"$T/sed.$4"
    for used in $(grep -o '/\(usr\|opt\)/[^<>"[:space:]]*' "$2" | awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2- | uniq); do
        real=$(resolve "$used") || continue
        case $used in
        *.xml)
            [ "$4" -lt 3 ] || continue
            # In a subshell: its own loop's variables are these too.
            (copy_xml "$used" "$real" "files$used" $(($4 + 1))) || continue
            now=files$used
            ;;
        *) now=$(copy_picture "$used" "$real") || continue ;;
        esac
        from=$(printf '%s\n' "$used" | sed 's/[][\.*^$|&/]/\\&/g')
        printf 's|%s|%s|g\n' "$from" "$(printf '%s\n' "$out/$now" | sed 's/[|&\\]/\\&/g')" >>"$T/sed.$4"
    done
    mkdir -p "$new/$(dirname "$3")" &&
        sed -f "$T/sed.$4" "$2" | awk -v final="$out/" -v staging="$new/" '
        /<wallpaper[ >]/ { held = $0; inside = 1; if ($0 ~ /<\/wallpaper>/) flush(); next }
        inside { held = held "\n" $0; if ($0 ~ /<\/wallpaper>/) flush(); next }
        { print }
        function flush(   text, ok, path) {
            inside = 0; ok = 1; text = held
            while (match(text, /<filename>[^<]*<\/filename>/)) {
                path = substr(text, RSTART + 10, RLENGTH - 21)
                if (index(path, final) != 1 || system("test -e \"" staging substr(path, length(final) + 1) "\"") != 0) ok = 0
                text = substr(text, RSTART + RLENGTH)
            }
            if (ok) print held
        }' >"$new/$3"
}

# Its wallpaper, from picture-uri (and picture-uri-dark, if it's another).
take_wallpaper() {
    uri=$(value_of org.gnome.desktop.background "$1")
    [ -n "$uri" ] || return 1
    path=$(unquote "$uri")
    real=$(resolve "$path") || { say "its $1, $path, isn't in its packages"; return 1; }
    case $path in
    *.xml) copy_xml "$path" "$real" "$2.xml" 1 || return 1 ;;
    *)
        now=$(copy_picture "$path" "$real") || return 1
        mv -f "$new/$now" "$new/$2.${now##*.}" || return 1
        ;;
    esac
    say "its $1: $path"
}
take_wallpaper picture-uri wallpaper
# Its dark one only if it comes from where the light one does, or later: a
# distribution that sets only picture-uri means its wallpaper for both,
# whatever GNOME's schema has as the default dark one.
dark=$(value_of org.gnome.desktop.background picture-uri-dark)
if [ -n "$dark" ] && [ "$dark" != "$(value_of org.gnome.desktop.background picture-uri)" ] &&
    [ "$(rank_of org.gnome.desktop.background picture-uri-dark)" -ge "$(rank_of org.gnome.desktop.background picture-uri)" ]; then
    take_wallpaper picture-uri-dark wallpaper-dark
fi

# ── Its settings, for the session ───────────────────────────────────────────

awk -F'\t' '!($1 == "org.gnome.desktop.background" && $2 ~ /^picture-uri/) { print $1, $2, $3 }' "$T/keys" >"$new/settings"
say "its settings: $(tr '\n' ';' <"$new/settings")"
printf '%s %s\n' "$id" "$release" >"$new/release"
chmod -R a+rX "$new"
printf '%s\n' "$format" >"$new/done"

# In place: this release's, over any earlier fetch of it; other releases' go.
rm -rf "$out.old"
[ ! -e "$out" ] || mv "$out" "$out.old"
mv "$new" "$out" || fail "couldn't keep what was fetched"
rm -rf "$out.old"
for other in "$base"/*; do
    [ -d "$other" ] && [ "$other" != "$out" ] && rm -rf "$other"
done
rm -f "$base"/failed-*

# Its themes, where the session looks (in place of an earlier fetch's).
mkdir -p "$dir/share/icons"
for link in "$dir/share/icons"/*; do
    [ -L "$link" ] || continue
    case $(readlink "$link") in "$base"/*) rm -f "$link" ;; esac
done
for theme in "$out/share/icons"/*; do
    [ -d "$theme" ] && ln -sfn "$theme" "$dir/share/icons/${theme##*/}"
done

# The wallpapers its Settings offer (Settings > Background), which can be
# many (GNOME's own too, each converted if it's JPEG XL): after this has
# ended, so that the desktop, which waits for its wallpaper and settings,
# isn't held up by them. Into the folder in place, and in place of the
# bundled lists (wt-wallpaper's, named <hash>-*.xml).
settings_lists() {
    new=$out
    mkdir -p "$out/share/gnome-background-properties"
    for list in "$T"/root/usr/share/gnome-background-properties/*.xml; do
        [ -f "$list" ] || continue
        copy_xml "/usr/share/gnome-background-properties/${list##*/}" "$list" \
            "share/gnome-background-properties/${list##*/}" 1
        grep -q '<wallpaper' "$out/share/gnome-background-properties/${list##*/}" ||
            rm -f "$out/share/gnome-background-properties/${list##*/}"
    done
    chmod -R a+rX "$out"
    lists=$dir/share/gnome-background-properties
    mkdir -p "$lists"
    rm -f "$lists"/branding-*.xml
    for list in "$out"/share/gnome-background-properties/*.xml; do
        [ -f "$list" ] || continue
        rm -f "$lists"/[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]-*.xml
        cp "$list" "$lists/branding-${list##*/}"
    done
    chmod -R a+rX "$dir/share" 2>/dev/null
    names=''
    for list in "$out"/share/gnome-background-properties/*.xml; do
        [ -f "$list" ] && names="$names ${list##*/}"
    done
    say "its Settings' wallpapers:${names:- none}"
}
(
    trap cleanup EXIT
    settings_lists
) </dev/null >/dev/null 2>&1 &
trap - EXIT

if has_wallpaper "$out"; then
    say "done: its own wallpaper"
    exit 0
fi
say "done, but it names no wallpaper of its own; using Terminal's bundled one"
fallback
