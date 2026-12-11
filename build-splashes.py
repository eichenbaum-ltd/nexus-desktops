#!/usr/bin/env python3
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
"""Builds the boot splashes Terminal brings for WSL's distributions, as
bundle/splash-<ID>.txt (<ID> being /etc/os-release's; or
splash-<ID>-<VERSION_ID>.txt, for a release that boots differently from the
distribution's others, which the pane looks for first), which the pane shows
while a distribution without a Plymouth theme of its own starts its desktop.
See "The boot splash" in README.md, and splash in WslEnhancedSession.cpp, whose
lines these files are written as.

Each one is made from the distribution's own packages, fetched from its own
repositories and only unpacked here, never installed:

- Where the distribution's boot splash is a Plymouth `two-step` theme (Fedora's,
  AlmaLinux's, Rocky's, CentOS's, Oracle Linux's and openSUSE's are; Ubuntu's,
  which build-runtime.sh makes itself, too): that theme, as Plymouth draws it
  in a VM - its background, the firmware logo's fallback, its watermark and its
  spinner, each where Plymouth puts it.
- Where it's a `script` theme, which can't be drawn (Debian's, Kali's), or there
  isn't one (Arch's): the distribution's logo, as its os-release's LOGO names
  it, on black, as Plymouth's text themes show it, with the spinner of the
  distribution's own Plymouth.

Run on any machine with Python 3.8 or later and bsdtar (libarchive-tools) and
zstd on its PATH, and the internet (build-runtime.sh runs it):

    python3 build-splashes.py [--only ID[,ID...]] [BUNDLE_DIR]

A distribution whose packages can't be had (its repository's down, or moved:
the URLs below name releases, which age) is skipped with a warning, and keeps
any splash already there; the pane then shows its logo, if it has one, or
Terminal's spinner on black. Red Hat Enterprise Linux's repositories need a
subscription: give one's URL in RHEL_REPO (and RHEL_APPSTREAM_REPO) to build
its. SUSE Linux Enterprise's branding comes from
SUSE's free container repositories (SLE BCI).
"""

import argparse
import base64
import bz2
import fnmatch
import gzip
import io
import lzma
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
import xml.etree.ElementTree as ET
from datetime import date

HERE = os.path.dirname(os.path.abspath(__file__))

# The two-step themes' images, the Red Hat family's logos packages and
# openSUSE's branding put where Plymouth's spinner theme looks.
RHEL_LOGOS = [
    'usr/share/pixmaps/system-logo-white.png',
    'usr/share/pixmaps/*-logo-white.png',
    'usr/share/icons/hicolor/256x256/apps/*-logo-icon.png',
]


def rpm_repos(*bases):
    return [('rpm', base) for base in bases if base]


# id: os-release's ID. packages: what to unpack (a name ending in ? is
# optional: one that only some releases split out). theme: the Plymouth theme
# to draw (None: the one the packages' plymouthd.conf or plymouthd.defaults
# names; False: none, the logo instead). logos: where the logo may be, first
# found wins. watermarks: for a two-step theme that has no watermark of its
# own, where the distribution's wordmark is, to put where the theme's would be
# (Oracle Linux's bgrt has none: its logos package only brands the charge
# theme, which it doesn't use).
DISTROS = [
    {
        'id': 'debian', 'name': 'Debian',
        'repos': [('deb', 'https://deb.debian.org/debian', 'trixie', 'main')],
        'packages': ['plymouth-themes', 'plymouth-theme-spinner?', 'desktop-base'],
        # desktop-base's theme is a script theme: Debian 13's, Ceratopsian,
        # is drawn as its script draws it (script_theme_lines); the logo,
        # if it's not there.
        'theme': False,
        'script_theme': 'ceratopsian',
        'logos': ['usr/share/desktop-base/debian-logos/logo-text-256.png',
                  'usr/share/desktop-base/debian-logos/logo-256.png',
                  'usr/share/icons/desktop-base/256x256/emblems/emblem-debian.png'],
    },
    {
        'id': 'kali', 'name': 'Kali Linux',
        'repos': [('deb', 'https://http.kali.org/kali', 'kali-rolling', 'main')],
        'packages': ['plymouth-themes', 'plymouth-theme-spinner?', 'kali-themes?', 'kali-themes-common?'],
        'theme': False,
        # Its own Plymouth theme (kali, a script) draws its logo in the
        # middle, on black: that logo, as its script has it.
        'logos': ['usr/share/plymouth/themes/kali/kali-logo.png',
                  'usr/share/images/kali-logos/logo-text-256.png',
                  'usr/share/images/kali-logos/logo-256.png'],
    },
    {
        'id': 'elxr', 'name': 'eLxr',
        'repos': [('deb', 'https://mirror.elxr.dev/elxr', 'aria', 'main')],
        'packages': ['plymouth-themes', 'plymouth-theme-spinner?', 'desktop-base', 'elxr-logos?'],
        'theme': False,
        # Its own Plymouth theme (elxr, a script, after Debian's emerald)
        # draws its logo and name in the middle: that image, as its script
        # has it.
        'logos': ['usr/share/plymouth/themes/elxr/logo+emerald.png',
                  'usr/share/desktop-base/elxr-logos/logo-text-256.png',
                  'usr/share/desktop-base/elxr-logos/logo-256.png'],
    },
    # Ubuntu's is bgrt too, with base-files' wordmark as its watermark.
    # build-runtime.sh makes splash-ubuntu.txt from the runtime's own release
    # (26.04); these are the older releases WSL offers, each from its own
    # packages, for the pane to try first ("<ID>-<VERSION_ID>").
    {
        'id': 'ubuntu-24.04', 'name': 'Ubuntu 24.04',
        'repos': [('deb', 'http://archive.ubuntu.com/ubuntu', 'noble-updates', 'main'),
                  ('deb', 'http://archive.ubuntu.com/ubuntu', 'noble', 'main')],
        'packages': ['plymouth-theme-spinner', 'base-files?'],
        'theme': 'bgrt',
        'logos': ['usr/share/pixmaps/ubuntu-logo-text-dark.png', 'usr/share/plymouth/ubuntu-logo.png'],
        'watermarks': ['usr/share/pixmaps/ubuntu-logo-text-dark.png', 'usr/share/plymouth/ubuntu-logo.png'],
    },
    {
        'id': 'ubuntu-22.04', 'name': 'Ubuntu 22.04',
        'repos': [('deb', 'http://archive.ubuntu.com/ubuntu', 'jammy-updates', 'main'),
                  ('deb', 'http://archive.ubuntu.com/ubuntu', 'jammy', 'main')],
        'packages': ['plymouth-theme-spinner', 'base-files?'],
        'theme': 'bgrt',
        'logos': ['usr/share/pixmaps/ubuntu-logo-text-dark.png', 'usr/share/plymouth/ubuntu-logo.png'],
        'watermarks': ['usr/share/pixmaps/ubuntu-logo-text-dark.png', 'usr/share/plymouth/ubuntu-logo.png'],
    },
    # Fedora's is bgrt (its plymouth.spec makes it the default) with the
    # spinner's images, fedora-logos's wordmark as their watermark. Plymouth
    # 26 (Fedora 45's) redrew the spinner, so Fedora 44, on 24.004.60, has
    # its own (splash-fedora-44.txt: the pane tries "<ID>-<VERSION_ID>"
    # first); "fedora" is 45's and later's.
    {
        'id': 'fedora', 'name': 'Fedora Linux',
        'repos': rpm_repos('https://dl.fedoraproject.org/pub/fedora/linux/releases/45/Everything/x86_64/os/',
                           'https://dl.fedoraproject.org/pub/fedora/linux/releases/44/Everything/x86_64/os/'),
        'packages': ['plymouth-theme-spinner', 'fedora-logos'],
        'theme': 'bgrt',
        'logos': RHEL_LOGOS,
    },
    {
        'id': 'fedora-44', 'name': 'Fedora Linux 44',
        'repos': rpm_repos('https://dl.fedoraproject.org/pub/fedora/linux/updates/44/Everything/x86_64/',
                           'https://dl.fedoraproject.org/pub/fedora/linux/releases/44/Everything/x86_64/os/'),
        'packages': ['plymouth-theme-spinner', 'fedora-logos'],
        'theme': 'bgrt',
        'logos': RHEL_LOGOS,
    },
    {
        'id': 'almalinux', 'name': 'AlmaLinux',
        'repos': rpm_repos('https://repo.almalinux.org/almalinux/10/BaseOS/x86_64/os/',
                           'https://repo.almalinux.org/almalinux/10/AppStream/x86_64/os/'),
        'packages': ['plymouth-theme-spinner', 'almalinux-logos'],
        'theme': 'bgrt',
        'logos': RHEL_LOGOS,
    },
    # AlmaLinux 9's and 8's, each from its own release ("almalinux" is 10's).
    {
        'id': 'almalinux-9', 'name': 'AlmaLinux 9',
        'repos': rpm_repos('https://repo.almalinux.org/almalinux/9/BaseOS/x86_64/os/',
                           'https://repo.almalinux.org/almalinux/9/AppStream/x86_64/os/'),
        'packages': ['plymouth-theme-spinner', 'almalinux-logos'],
        'theme': 'bgrt',
        'logos': RHEL_LOGOS,
    },
    {
        'id': 'almalinux-8', 'name': 'AlmaLinux 8',
        'repos': rpm_repos('https://repo.almalinux.org/almalinux/8/BaseOS/x86_64/os/',
                           'https://repo.almalinux.org/almalinux/8/AppStream/x86_64/os/'),
        'packages': ['plymouth-theme-spinner', 'almalinux-logos'],
        'theme': 'bgrt',
        'logos': RHEL_LOGOS,
    },
    {
        'id': 'rocky', 'name': 'Rocky Linux',
        'repos': rpm_repos('https://dl.rockylinux.org/pub/rocky/10/BaseOS/x86_64/os/',
                           'https://dl.rockylinux.org/pub/rocky/10/AppStream/x86_64/os/'),
        'packages': ['plymouth-theme-spinner', 'rocky-logos'],
        'theme': 'bgrt',
        'logos': RHEL_LOGOS,
    },
    # Rocky 9's (RLCPlus 9: Rocky Linux from CIQ), from its own release
    # ("rocky" is 10's).
    {
        'id': 'rocky-9', 'name': 'Rocky Linux 9',
        'repos': rpm_repos('https://dl.rockylinux.org/pub/rocky/9/BaseOS/x86_64/os/',
                           'https://dl.rockylinux.org/pub/rocky/9/AppStream/x86_64/os/'),
        'packages': ['plymouth-theme-spinner', 'rocky-logos'],
        'theme': 'bgrt',
        'logos': RHEL_LOGOS,
    },
    {
        'id': 'centos', 'name': 'CentOS Stream',
        'repos': rpm_repos('https://mirror.stream.centos.org/10-stream/BaseOS/x86_64/os/',
                           'https://mirror.stream.centos.org/10-stream/AppStream/x86_64/os/'),
        'packages': ['plymouth-theme-spinner', 'centos-logos'],
        'theme': 'bgrt',
        'logos': RHEL_LOGOS,
    },
    {
        'id': 'ol', 'name': 'Oracle Linux',
        'repos': rpm_repos('https://yum.oracle.com/repo/OracleLinux/OL9/baseos/latest/x86_64/',
                           'https://yum.oracle.com/repo/OracleLinux/OL9/appstream/x86_64/',
                           'https://yum.oracle.com/repo/OracleLinux/OL8/baseos/latest/x86_64/',
                           'https://yum.oracle.com/repo/OracleLinux/OL8/appstream/x86_64/'),
        'packages': ['plymouth-theme-spinner', 'oracle-logos'],
        'theme': 'bgrt',
        'logos': RHEL_LOGOS,
        'watermarks': ['usr/share/pixmaps/fedora-gdm-logo.png'],
    },
    # Oracle Linux 8's, from its own release ("ol" is 9's).
    {
        'id': 'ol-8', 'name': 'Oracle Linux 8',
        'repos': rpm_repos('https://yum.oracle.com/repo/OracleLinux/OL8/baseos/latest/x86_64/',
                           'https://yum.oracle.com/repo/OracleLinux/OL8/appstream/x86_64/'),
        'packages': ['plymouth-theme-spinner', 'oracle-logos'],
        'theme': 'bgrt',
        'logos': RHEL_LOGOS,
        'watermarks': ['usr/share/pixmaps/fedora-gdm-logo.png'],
    },
    # Oracle Linux 7's is the theme its plymouth package names as the default
    # (charge, two-step, before Enterprise Linux 8 moved to bgrt), with
    # oracle-logos' images; its logo if that can't be drawn.
    {
        'id': 'ol-7', 'name': 'Oracle Linux 7',
        'repos': rpm_repos('https://yum.oracle.com/repo/OracleLinux/OL7/latest/x86_64/'),
        'packages': ['plymouth', 'plymouth-theme-charge?', 'plymouth-plugin-two-step?', 'oracle-logos'],
        'theme': None,
        'logos': RHEL_LOGOS,
        'watermarks': ['usr/share/pixmaps/fedora-gdm-logo.png'],
    },
    {
        'id': 'rhel', 'name': 'Red Hat Enterprise Linux',
        'repos': rpm_repos(os.environ.get('RHEL_REPO'), os.environ.get('RHEL_APPSTREAM_REPO')),
        'packages': ['plymouth-theme-spinner', 'redhat-logos'],
        'theme': 'bgrt',
        'logos': RHEL_LOGOS,
        'needs': 'RHEL_REPO',
    },
    {
        'id': 'azurelinux', 'name': 'Azure Linux',
        'repos': rpm_repos('https://packages.microsoft.com/azurelinux/4/prod/base/x86_64/',
                           'https://packages.microsoft.com/azurelinux/3.0/prod/base/x86_64/'),
        'packages': ['plymouth', 'azurelinux-logos'],
        'theme': None,
        'logos': ['usr/share/pixmaps/azurelinux*.png', 'usr/share/pixmaps/system-logo*.png',
                  'usr/share/icons/hicolor/256x256/apps/azurelinux*.png'],
    },
    {
        'id': 'opensuse-tumbleweed', 'name': 'openSUSE Tumbleweed',
        'repos': rpm_repos('https://download.opensuse.org/tumbleweed/repo/oss/'),
        'packages': ['plymouth', 'plymouth-theme-bgrt', 'plymouth-theme-spinner', 'plymouth-branding-openSUSE'],
        'theme': None,
        'logos': ['usr/share/pixmaps/distribution-logos/light-dual-branding.png',
                  'usr/share/pixmaps/distribution-logos/light-inline.png',
                  'usr/share/pixmaps/distribution-logos/*.png'],
    },
    {
        'id': 'opensuse-leap', 'name': 'openSUSE Leap',
        'repos': rpm_repos('https://download.opensuse.org/distribution/leap/16.1/repo/oss/',
                           'https://download.opensuse.org/distribution/leap/16.0/repo/oss/'),
        # Leap 16 has no plymouth-branding-Leap: bgrt (as Tumbleweed's), with
        # its own logos where the firmware's logo would be.
        'packages': ['plymouth', 'plymouth-theme-bgrt', 'plymouth-theme-spinner', 'plymouth-branding-Leap?',
                     'distribution-logos-openSUSE-Leap?'],
        'theme': 'bgrt',
        'logos': ['usr/share/pixmaps/distribution-logos/light-dual-branding.png',
                  'usr/share/pixmaps/distribution-logos/light-inline.png',
                  'usr/share/pixmaps/distribution-logos/*.png'],
    },
    # SUSE Linux Enterprise's branding is in SUSE's free container
    # repositories (SLE BCI), no subscription needed: its SLE theme, a script
    # theme (sle_lines), the same in 15 and 16. Its logo, if not.
    {
        'id': 'sles', 'name': 'SUSE Linux Enterprise',
        'repos': rpm_repos('https://updates.suse.com/SUSE/Products/SLE-BCI/16.1/x86_64/product/',
                           'https://updates.suse.com/SUSE/Products/SLE-BCI/16.0/x86_64/product/',
                           'https://updates.suse.com/SUSE/Products/SLE-BCI/15-SP7/x86_64/product/'),
        'packages': ['plymouth-branding-SLE'],
        'theme': False,
        'script_theme': 'SLE',
        'logos': ['usr/share/plymouth/themes/SLE/logo.png'],
    },
    {
        'id': 'arch', 'name': 'Arch Linux',
        'repos': [('pacman', 'https://geo.mirror.pkgbuild.com', 'core'),
                  ('pacman', 'https://geo.mirror.pkgbuild.com', 'extra')],
        'packages': ['filesystem', 'plymouth'],
        # Arch doesn't start Plymouth by default; its logo, as os-release's
        # LOGO=archlinux-logo names it.
        'theme': False,
        'logos': ['usr/share/pixmaps/archlinux-logo.png'],
    },
]

# What a PNG may weigh: the probe's limit (splash_png) is 256 KiB for what
# comes through wsl.exe; these come from a file, but the pane decodes each.
MAX_PNG = 512 * 1024
# A script theme's artwork is bigger (Ceratopsian's glow is nearly 1 MiB).
MAX_SPRITE_PNG = 2 * 1024 * 1024
MAX_FRAMES = 120


def warn(message):
    print(f'warning: {message}', file=sys.stderr)


def fetch(url):
    request = urllib.request.Request(url, headers={'User-Agent': 'nexus-terminal-build-splashes'})
    with urllib.request.urlopen(request, timeout=120) as response:
        return response.read()


def decompress(data, name):
    if name.endswith('.gz'):
        return gzip.decompress(data)
    if name.endswith('.xz'):
        return lzma.decompress(data)
    if name.endswith('.bz2'):
        return bz2.decompress(data)
    if name.endswith('.zst'):
        return subprocess.run(['zstd', '-dcq'], input=data, check=True, capture_output=True).stdout
    return data


# ─── Finding packages ────────────────────────────────────────────────────────

def _rpm_segments(version):
    return re.findall(r'[0-9]+|[A-Za-z]+|~|\^', version)


def rpmvercmp(a, b):
    """rpm's version comparison, enough for picking a repository's newest."""
    if a == b:
        return 0
    sa, sb = _rpm_segments(a), _rpm_segments(b)
    for x, y in zip(sa, sb):
        if x == y:
            continue
        if x == '~' or y == '~':
            return -1 if x == '~' else 1
        if x == '^' or y == '^':
            return 1 if x == '^' else -1
        if x.isdigit() and y.isdigit():
            return (int(x) > int(y)) - (int(x) < int(y))
        if x.isdigit() != y.isdigit():
            return 1 if x.isdigit() else -1
        return (x > y) - (x < y)
    rest_a, rest_b = sa[len(sb):], sb[len(sa):]
    if rest_a:
        return -1 if rest_a[0] == '~' else 1
    if rest_b:
        return 1 if rest_b[0] == '~' else -1
    return 0


def deb_index(base, suite, component):
    """{package: (version, url)} from a Debian repository's Packages index."""
    packages = {}
    for name in ('Packages.xz', 'Packages.gz'):
        try:
            text = decompress(fetch(f'{base}/dists/{suite}/{component}/binary-amd64/{name}'), name)
            break
        except Exception as error:
            last = error
    else:
        raise RuntimeError(f'no Packages index at {base} {suite}/{component}: {last}')
    for stanza in text.decode('utf-8', 'replace').split('\n\n'):
        fields = dict(re.findall(r'^([A-Za-z-]+): ?(.*)$', stanza, re.M))
        if 'Package' in fields and 'Filename' in fields:
            name = fields['Package']
            version = fields.get('Version', '')
            if name not in packages or debcmp(version, packages[name][0]) > 0:
                packages[name] = (version, f"{base}/{fields['Filename']}")
    return packages


def debcmp(a, b):
    # Good enough to pick the newest of one suite's (there's seldom more than one).
    return rpmvercmp(a.replace(':', '.'), b.replace(':', '.'))


def rpm_index(base):
    """{package: (version, url)} from an rpm-md repository's primary metadata."""
    base = base.rstrip('/') + '/'
    repomd = ET.fromstring(fetch(base + 'repodata/repomd.xml'))
    ns = {'repo': 'http://linux.duke.edu/metadata/repo'}
    location = None
    for data in repomd.findall('repo:data', ns):
        if data.get('type') == 'primary':
            location = data.find('repo:location', ns).get('href')
    if not location:
        raise RuntimeError(f'no primary metadata at {base}')
    primary = decompress(fetch(base + location), location)
    common = '{http://linux.duke.edu/metadata/common}'
    packages = {}
    for _, element in ET.iterparse(io.BytesIO(primary)):
        if element.tag != common + 'package':
            continue
        name = element.findtext(common + 'name')
        arch = element.findtext(common + 'arch')
        if arch in ('x86_64', 'noarch'):
            v = element.find(common + 'version')
            version = f"{v.get('epoch') or 0}:{v.get('ver')}-{v.get('rel')}"
            href = element.find(common + 'location').get('href')
            if name not in packages or rpmvercmp(version, packages[name][0]) > 0:
                packages[name] = (version, base + href)
        element.clear()
    return packages


def pacman_index(base, repo):
    """{package: (version, url)} from an Arch repository's database."""
    url = f'{base}/{repo}/os/x86_64/{repo}.db'
    data = fetch(url)
    if data[:4] == b'\x28\xb5\x2f\xfd':
        data = decompress(data, '.zst')
    packages = {}
    with tarfile.open(fileobj=io.BytesIO(data)) as db:
        for member in db.getmembers():
            if not member.name.endswith('/desc'):
                continue
            desc = db.extractfile(member).read().decode('utf-8', 'replace')
            fields = dict(re.findall(r'%([A-Z]+)%\n([^\n]*)', desc))
            if 'NAME' in fields and 'FILENAME' in fields:
                packages[fields['NAME']] = (fields.get('VERSION', ''), f"{base}/{repo}/os/x86_64/{fields['FILENAME']}")
    return packages


def find_packages(distro):
    """The newest of each package in the first of the distribution's
    repositories that has it (they're listed newest release first)."""
    found = {}
    required = [n for n in distro['packages'] if not n.endswith('?')]
    for repo in distro['repos']:
        if found and all(n in found for n in required):
            break
        kind = repo[0]
        try:
            if kind == 'deb':
                index = deb_index(*repo[1:])
            elif kind == 'rpm':
                index = rpm_index(repo[1])
            else:
                index = pacman_index(*repo[1:])
        except Exception as error:
            warn(f"{distro['name']}: {repo[1]}: {error}")
            continue
        for name in distro['packages']:
            name = name.rstrip('?')
            if name in index and name not in found:
                found[name] = index[name]
    return found


# ─── Unpacking ───────────────────────────────────────────────────────────────

def unpack(package, root):
    """Unpacks a .deb, .rpm or .pkg.tar.* into root, with bsdtar."""
    with tempfile.TemporaryDirectory() as scratch:
        path = os.path.join(scratch, 'package')
        with open(path, 'wb') as file:
            file.write(package)
        if package[:8] == b'!<arch>\n':
            # A .deb: an ar archive with data.tar.* in it.
            subprocess.run(['bsdtar', '-xf', path, '-C', scratch], check=True)
            data = [n for n in os.listdir(scratch) if n.startswith('data.tar')]
            if not data:
                raise RuntimeError('a .deb without data.tar')
            path = os.path.join(scratch, data[0])
        subprocess.run(['bsdtar', '-xf', path, '-C', root, '--no-same-owner', '--no-same-permissions'],
                       check=True, capture_output=True)


# ─── The splash, from the unpacked files ─────────────────────────────────────

def ini_value(path, section, key):
    here = False
    try:
        with open(path, encoding='utf-8', errors='replace') as file:
            for line in file:
                line = line.strip()
                if line.startswith('['):
                    here = line.replace(' ', '').replace('\t', '') == f"[{section}]".replace(' ', '')
                    continue
                if here and '=' in line:
                    name, value = line.split('=', 1)
                    if name.strip() == key:
                        return value.strip()
    except OSError:
        pass
    return None


def alignment(value, default):
    if value and re.fullmatch(r'[0-9]*\.?[0-9]+', value):
        return ('0' + value) if value.startswith('.') else value
    return default


def inside(root, path):
    """A path from a package's files (absolute, as Plymouth's are) in root,
    following symbolic links as the distribution would: an absolute target
    is in root too, never on this machine. None if it leads out of root."""
    real_root = os.path.realpath(root)
    parts = [p for p in path.split('/') if p and p != '.']
    current = real_root
    hops = 0
    while parts:
        part = parts.pop(0)
        if part == '..':
            current = os.path.dirname(current) if current != real_root else real_root
            continue
        candidate = os.path.join(current, part)
        if os.path.islink(candidate):
            hops += 1
            if hops > 40:
                return None
            target = os.readlink(candidate)
            if target.startswith('/'):
                current = real_root
            parts = [p for p in target.split('/') if p and p != '.'] + parts
            continue
        current = candidate
    return current if current == real_root or current.startswith(real_root + os.sep) else None


def png(path, root=None, limit=MAX_PNG):
    if path and root and os.path.islink(path):
        path = inside(root, os.path.relpath(path, os.path.realpath(root)))
    if not path or not os.path.isfile(path):
        return None
    with open(path, 'rb') as file:
        data = file.read()
    if not data.startswith(b'\x89PNG\r\n\x1a\n') or len(data) > limit:
        return None
    return base64.b64encode(data).decode('ascii')


def glob_in(root, patterns):
    for pattern in patterns:
        directory = inside(root, os.path.dirname(pattern))
        if not directory or not os.path.isdir(directory):
            continue
        for name in sorted(os.listdir(directory)):
            if fnmatch.fnmatch(name, os.path.basename(pattern)):
                if (data := png(os.path.join(directory, name), root)):
                    return data, os.path.join(os.path.dirname(pattern), name)
    return None, None


def numbered(directory, prefix):
    if not directory or not os.path.isdir(directory):
        return []
    names = [n for n in os.listdir(directory) if re.fullmatch(rf'{prefix}-[0-9]+\.png', n)]
    return [os.path.join(directory, n) for n in sorted(names)]


def theme_file(root, theme):
    if theme is False:
        return None
    if theme is None:
        for conf in ('etc/plymouth/plymouthd.conf', 'usr/share/plymouth/plymouthd.defaults'):
            name = ini_value(os.path.join(root, conf), 'Daemon', 'Theme')
            if name and '/' not in name:
                theme = name
                break
    if not theme:
        return None
    path = inside(root, f'usr/share/plymouth/themes/{theme}/{theme}.plymouth')
    return path if path and os.path.isfile(path) else None


def ceratopsian_lines(root, theme_dir):
    """Debian 13's Ceratopsian, as ceratopsian.script draws it: a plain
    background (its top and bottom colours are the same), the frill with its
    glow over it in the bottom-right corner, `coef` of the screen's shorter
    side tall, and the Debian wordmark in the bottom-left corner, 1% in, at its
    own size but no wider than `logoscale` of the screen. No spinner. Its
    numbers are read from the script, in case a release changes them."""
    try:
        with open(os.path.join(theme_dir, 'ceratopsian.script'), encoding='utf-8', errors='replace') as file:
            script = file.read()
    except OSError:
        return None
    number = r'([0-9]*\.?[0-9]+)'
    colour = re.search(rf'Window\.SetBackgroundTopColor\s*\(\s*{number}\s*,\s*{number}\s*,\s*{number}\s*\)', script)
    coef = re.search(rf'\bcoef\s*=\s*{number}\s*;', script)
    logoscale = re.search(rf'\blogoscale\s*=\s*{number}\s*;', script)
    images = {name: png(os.path.join(theme_dir, f'{name}.png'), root, MAX_SPRITE_PNG)
              for name in ('frill', 'glow', 'logo')}
    if not colour or not images['frill']:
        return None
    rgb = ''.join(f'{min(255, round(float(c) * 255)):02x}' for c in colour.groups())
    size = coef.group(1) if coef else '0.6'
    logo_width = logoscale.group(1) if logoscale else '0.1'
    lines = [f'splash-colour={rgb}']
    # In the script's order of depth: the wordmark, the frill, its glow.
    if images['logo']:
        lines.append(f"splash-sprite=0.01 0.99 0 1 0 {logo_width} {images['logo']}")
    lines.append(f"splash-sprite=1 1 1 1 {size} 0 {images['frill']}")
    if images['glow']:
        lines.append(f"splash-sprite=1 1 1 1 {size} 0 {images['glow']}")
    return lines


def png_size(path):
    """A PNG's width and height, from its header; None if it isn't one."""
    try:
        with open(path, 'rb') as file:
            head = file.read(24)
    except OSError:
        return None
    if head[:8] != b'\x89PNG\r\n\x1a\n' or head[12:16] != b'IHDR':
        return None
    return int.from_bytes(head[16:20], 'big'), int.from_bytes(head[20:24], 'big')


def sle_lines(root, theme_dir):
    """SUSE Linux Enterprise's SLE theme (15's and 16's are the same), as
    SLE.script draws it on boot: its background colour, background.png
    stretched over the whole screen, its four progress-N.png frames turning
    every 25 refreshes (half a second, at Plymouth's 50 a second), centred
    across and their top a quarter of the way down, and logo.png centred
    across, its top two of its heights from the bottom. Its colour is read from
    the script, in case a release changes it."""
    try:
        with open(os.path.join(theme_dir, 'SLE.script'), encoding='utf-8', errors='replace') as file:
            script = file.read()
    except OSError:
        return None
    number = r'([0-9]*\.?[0-9]+)'
    colour = re.search(rf'Window\.SetBackgroundTopColor\s*\(\s*{number}\s*,\s*{number}\s*,\s*{number}\s*\)', script)
    background = png(os.path.join(theme_dir, 'background.png'), root, MAX_SPRITE_PNG)
    logo = png(os.path.join(theme_dir, 'logo.png'), root, MAX_SPRITE_PNG)
    frames = [png(os.path.join(theme_dir, f'progress-{i}.png'), root) for i in range(4)]
    if not colour or not logo or not all(frames):
        return None
    rgb = ''.join(f'{min(255, round(float(c) * 255)):02x}' for c in colour.groups())
    lines = [f'splash-colour={rgb}']
    if background:
        lines.append(f'splash-backdrop={background}')
    # Its top 2 of its heights above the bottom: anchored 2 down itself.
    lines.append(f'splash-sprite=0.5 1 0.5 2 0 0 {logo}')
    # The pane centres a spinner on its place: the frames' top a quarter
    # down, so their centre half their height below that (on a 1080-pixel
    # screen, near enough on others).
    size = png_size(os.path.join(theme_dir, 'progress-0.png'))
    y = 0.25 + (size[1] / 2 / 1080 if size else 0)
    lines.append(f'splash-spinner=0.5 {y:.4f} 500')
    lines += [f'splash-frame={f}' for f in frames]
    return lines


# Script themes that can be drawn, by name: each from its own script.
SCRIPT_THEMES = {'ceratopsian': ceratopsian_lines, 'SLE': sle_lines}


def splash_lines(distro, root):
    """The splash's lines (see splash in WslEnhancedSession.cpp), and what it is."""
    lines = []
    kind = None
    if (name := distro.get('script_theme')) in SCRIPT_THEMES:
        theme_dir = inside(root, f'usr/share/plymouth/themes/{name}')
        if theme_dir and os.path.isdir(theme_dir) and (drawn := SCRIPT_THEMES[name](root, theme_dir)):
            return drawn, f'its Plymouth theme, {name} (script), as its script draws it'
    theme = theme_file(root, distro['theme'])
    if theme and ini_value(theme, 'Plymouth Theme', 'ModuleName') == 'two-step':
        image_dir = ini_value(theme, 'two-step', 'ImageDir') or os.path.relpath(os.path.dirname(theme), root)
        image_dir = inside(root, image_dir)
        colour = (ini_value(theme, 'two-step', 'BackgroundStartColor') or '').lower()
        colour = re.sub(r'^(0x|#)', '', colour)
        lines.append(f"splash-colour={colour if re.fullmatch(r'[0-9a-f]{6}', colour) else '000000'}")
        firmware = ini_value(theme, 'boot-up', 'UseFirmwareBackground') or ini_value(theme, 'two-step', 'UseFirmwareBackground')
        if firmware == 'true' and (data := png(image_dir and os.path.join(image_dir, 'bgrt-fallback.png'), root)):
            lines.append(f'splash-emblem={data}')
        watermark_from = None
        data = png(image_dir and os.path.join(image_dir, 'watermark.png'), root)
        if not data and distro.get('watermarks'):
            data, watermark_from = glob_in(root, distro['watermarks'])
        if data:
            x = alignment(ini_value(theme, 'two-step', 'WatermarkHorizontalAlignment'), '0.5')
            y = alignment(ini_value(theme, 'two-step', 'WatermarkVerticalAlignment'), '0.96')
            lines.append(f'splash-image={x} {y} {data}')
        has_image = len(lines) > 1
        frames = numbered(image_dir, 'throbber') or numbered(image_dir, 'animation')
        if frames:
            x = alignment(ini_value(theme, 'two-step', 'HorizontalAlignment'), '0.5')
            y = alignment(ini_value(theme, 'two-step', 'VerticalAlignment'), '0.5')
            frames = [f for f in (png(f, root) for f in frames[:MAX_FRAMES]) if f]
            lines.append(f'splash-spinner={x} {y} {2000 // max(len(frames), 1)}')
            lines += [f'splash-frame={f}' for f in frames]
        if has_image or frames:
            kind = f"its Plymouth theme, {os.path.basename(theme)[:-len('.plymouth')]} (two-step)"
            if watermark_from:
                kind += f', with its wordmark ({watermark_from})'
        # A theme with nothing of the distribution's in it in a VM (no
        # watermark, no fallback for the firmware logo): its logo too, where
        # the firmware's would be, so it's recognisably the distribution's.
        if kind and not has_image:
            data, where = glob_in(root, distro['logos'])
            if data:
                lines.insert(1, f'splash-emblem={data}')
                kind += f', with its logo ({where})'
    if not kind:
        lines = []
        data, where = glob_in(root, distro['logos'])
        if not data:
            return None, None
        lines.append('splash-colour=000000')
        lines.append(f'splash-image=0.5 0.45 {data}')
        kind = f'its logo ({where}), on black'
        frames = [f for f in (png(f, root) for f in numbered(inside(root, 'usr/share/plymouth/themes/spinner'), 'throbber')[:MAX_FRAMES]) if f]
        if frames:
            lines.append(f'splash-spinner=0.5 0.7 {2000 // len(frames)}')
            lines += [f'splash-frame={f}' for f in frames]
            kind += ", with its Plymouth's spinner"
    return lines, kind


def build(distro, out):
    if distro.get('needs') and not os.environ.get(distro['needs']):
        warn(f"{distro['name']}: skipped; its repository needs a subscription (set {distro['needs']})")
        return False
    found = find_packages(distro)
    if not found:
        warn(f"{distro['name']}: none of its packages could be found; skipped")
        return False
    for name in distro['packages']:
        if not name.endswith('?') and name not in found:
            warn(f"{distro['name']}: no package {name}")
    with tempfile.TemporaryDirectory() as root:
        for name, (version, url) in found.items():
            try:
                unpack(fetch(url), root)
            except Exception as error:
                warn(f"{distro['name']}: couldn't unpack {name} {version}: {error}")
        lines, kind = splash_lines(distro, root)
    if not lines:
        warn(f"{distro['name']}: nothing to make a splash of in {', '.join(found)}; skipped")
        return False
    packages = ', '.join(f'{n} {v}' for n, (v, _) in sorted(found.items()))
    path = os.path.join(out, f"splash-{distro['id']}.txt")
    with open(path + '.part', 'w', encoding='utf-8', newline='\n') as file:
        file.write(f"# {distro['name']}'s boot splash: {kind}. From {packages}\n")
        file.write(f"# ({date.today().isoformat()}), as the helper's probe would print it. Written by\n")
        file.write("# build-splashes.py; shown for a distribution without a Plymouth theme of its own.\n")
        file.write('\n'.join(lines) + '\n')
    os.replace(path + '.part', path)
    print(f"{distro['name']}: {os.path.basename(path)}, {kind}", file=sys.stderr)
    return True


# Shows what a distribution's repositories have to make a splash of: the
# packages whose names look like its branding, and the logos and Plymouth
# files in the ones its entry names. To find what an entry should name.
PROBE_NAMES = re.compile(r'plymouth|logo|branding|theme|desktop-base|artwork|wallpaper|icon')
PROBE_FILES = re.compile(r'(plymouth/|pixmaps/|logo|emblem|distributor).*\.(png|svg|plymouth|script)$')


def probe(distro):
    print(f"== {distro['name']} ({distro['id']})")
    names = set()
    for repo in distro['repos']:
        try:
            if repo[0] == 'deb':
                index = deb_index(*repo[1:])
            elif repo[0] == 'rpm':
                index = rpm_index(repo[1])
            else:
                index = pacman_index(*repo[1:])
        except Exception as error:
            print(f'  ! {repo[1]}: {error}')
            continue
        names.update(n for n in index if PROBE_NAMES.search(n) and distro['id'].split('-')[0][:4] in n.lower()
                     or n.startswith(('plymouth', 'desktop-base', 'distribution-logos')))
    print('  packages: ' + ' '.join(sorted(names)))
    found = find_packages(distro)
    with tempfile.TemporaryDirectory() as root:
        for name, (version, url) in found.items():
            try:
                unpack(fetch(url), root)
            except Exception as error:
                print(f'  ! {name}: {error}')
        for folder, _, files in os.walk(root):
            for file in files:
                path = os.path.relpath(os.path.join(folder, file), root)
                if PROBE_FILES.search(path):
                    print('  ' + path)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('bundle', nargs='?', default=os.path.join(HERE, 'bundle'))
    parser.add_argument('--only', help='IDs to build, comma-separated (default: all)')
    parser.add_argument('--probe', action='store_true',
                        help="list each distribution's branding packages and files instead of building")
    args = parser.parse_args()
    for tool in ('bsdtar', 'zstd'):
        if not shutil.which(tool):
            sys.exit(f'build-splashes.py needs {tool} (libarchive-tools, zstd)')
    wanted = set(args.only.split(',')) if args.only else None
    if args.probe:
        for d in DISTROS:
            if wanted is None or d['id'] in wanted:
                probe(d)
        return
    os.makedirs(args.bundle, exist_ok=True)
    built = [d['id'] for d in DISTROS if (wanted is None or d['id'] in wanted) and build(d, args.bundle)]
    print(f"boot splashes: {', '.join(built) or 'none'}", file=sys.stderr)


if __name__ == '__main__':
    main()
