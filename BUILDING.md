# The desktops for Enhanced session

x64 builds of Nexus Terminal download complete Linux desktops (this repository's releases), so the monitor
button in the menu bar works in a WSL 2 distribution without installing
packages in it. GNOME is shown by its own Remote Desktop server
(`gnome-remote-desktop`); Xfce and Cinnamon, which have none, by xrdp.

| Distribution | Desktop | Layers, top first |
| --- | --- | --- |
| Ubuntu | Ubuntu's GNOME | `ubuntu`, `gnome`, `apps`, `base` |
| Debian, Fedora, AlmaLinux, Rocky, CentOS, RHEL, Oracle Linux | GNOME | `gnome`, `apps`, `base` (and `fedora`, `el`) |
| openSUSE, SLES | GNOME | `sle`, `gnome`, `apps`, `base` |
| Kali | Xfce | `xfce`, `xrdp`, `apps`, `base` |
| Any, chosen under View > Desktop | Xfce or Cinnamon | `xfce` or `cinnamon`, `xrdp`, `apps`, `base` |

`choose_desktop` in `WslEnhancedSession.cpp` decides: the profile's
`enhancedSessionDesktop` (View > Desktop), then `/etc/windows-terminal/desktop`
in the distribution, then the distribution's own desktop, from `ID` in
`/etc/os-release`.

## Layers

The desktops share what they can. Each is a stack of layers that overlayfs
puts together, read-only, with the files of the layer on top winning:

| Layer | What it is |
| --- | --- |
| `base` | Ubuntu 26.04 cut down to Mesa, PipeWire, D-Bus, GTK 3, fonts and icons, with `wt-host` and the session scripts |
| `apps` | The applications of Ubuntu 26.04's default install that work in WSL, for every desktop: Text Editor, Papers, Loupe, Showtime, Archive Manager, Calculator, System Monitor, Disk Usage, Characters, Fonts, Passwords and Keys, Rhythmbox, LibreOffice, on `base` |
| `gnome` | GNOME 50 with GNOME's own Remote Desktop server, and GNOME's own applications: Files, Ptyxis, Settings, Help, on `apps` |
| `ubuntu` | Ubuntu's session mode, dock, desktop icons, Yaru theme and font, on `gnome` |
| `xrdp` | xrdp 0.10.6.1 and xorgxrdp 0.10.5, built from upstream with the patches below, and Xorg: for the desktops with no Remote Desktop server of their own, on `apps` |
| `xfce` | Xfce (Kali's desktop) in Kali's look for every distribution: Kali's panel, Kali-Dark and Flat-Remix's icons (for Ubuntu, Kali-Orange-Dark and Flat-Remix-Orange-Dark recoloured to Yaru's orange, #FF7446, with the Desktop folder fading into Ubuntu's aubergine, #77216F, by `src/recolour.py`), from Kali's `kali-themes-common` (GPL-3.0+); Thunar, Terminal, Mousepad, Ristretto; on `xrdp` |
| `cinnamon` | Cinnamon (Linux Mint's desktop), Nemo, GNOME Terminal, Mint-Y's icons and, for Ubuntu, the Mint-Y-Yaru theme, on `xrdp` |

Kali-Dark is published only in Kali's own archive, so building the `xfce`
layer downloads `kali-themes-common` from it, checked as apt checks it: the
archive's index signed by Kali's archive key (pinned in `layers/xfce/setup.sh`
by fingerprint), the package by the hash the index gives. Kali's logos and
wallpapers aren't taken: Kali's own desktop gets them from Kali at its first
start (`wt-branding`). The desktops that xrdp shows take the distribution's
wallpaper as GNOME does (`src/x11-wallpaper.sh`, in the `xrdp` layer).

Every desktop's terminal (Ptyxis, Xfce's Terminal, GNOME Terminal) opens in
the user's distribution, through `wt-host`, not in the runtime, which has no
package manager.

Every desktop also gets Firefox and Thunderbird: Ubuntu's are snaps, which
can't run here, and Mozilla's builds can't be shipped with the desktop, so
`wt-mozilla` fetches Mozilla's latest the first time the desktop starts (and
monthly after), into `apps/` beside the layers. They're in the menu, the
default browser and mail client, and on the dock once they're there.

GNOME's dock pins what Ubuntu's does (`ubuntu-settings`): Firefox,
Thunderbird, Files, Rhythmbox, LibreOffice Writer and Help; not App Center,
a snap. The Ubuntu layer keeps every Yaru accent colour for Settings >
Appearance.

`layers/<name>/` defines each: `packages` to install, `parent` (the layer it
goes on), `setup.sh` (run on the result while building it) and `session.sh`
(how the desktop starts; see below).

A distribution only gets the layers of its own desktop, and a new version of
one layer leaves the others in place. As each layer is built on top of the
ones below it, overlayfs records a deletion as a whiteout (a 0/0 character
device), which tar carries, and the caches that depend on every layer below
(`ld.so.cache`, GSettings schemas, icon, font and MIME caches) are the top
layer's own.

| File | What it is |
| --- | --- |
| `build-runtime.sh` | Builds the layers; run as root on x86_64 Debian or Ubuntu |
| `bundle/layers.txt` | Each layer's name, version and number of parts |
| `bundle/<name>-x86_64.tar.zst.NN` | Each layer, in parts small enough for GitHub |
| `bundle/busybox-x86_64` | Static BusyBox: unpacks the layers and sets up the namespace |
| `bundle/zstd-x86_64` | Static zstd: decompresses the layers, in seconds rather than BusyBox xz's half minute |
| `looks.list` | Each distribution's look: light or dark, background colour, wallpaper |
| `src/wt-host.c` | Lets the desktop run programs in the user's distribution |
| `src/startwm.sh` | The session, up to its D-Bus |
| `src/session.sh` | The rest: the distribution's look, then the desktop's `session.sh` |
| `src/wt-wallpaper.sh` | Fetches the distribution's wallpaper |
| `build-splashes.py` | Builds the distributions' boot splashes, `bundle/splash-<ID>.txt` (see below) |
| `src/wt-mozilla.sh` | Fetches Firefox and Thunderbird from Mozilla |
| `src/Mint-Y-Yaru.zip` | Mint-Y-Yaru, Mint-Y-Dark in Ubuntu's Yaru colours (github.com/adinmaccabee/Mint-Y-Yaru): Cinnamon's theme for Ubuntu |
| `src/wt-auth.sh` | xrdp's login (PAM): only the desktop's one-time secret, which Terminal sends as the password |
| `src/xrdp-fast-resize.patch` | Resizes with a Reset Graphics PDU, keeping the graphics pipeline, instead of the deactivation-reactivation sequence: about 35 ms instead of about 4 s with Windows' client |
| `src/xrdp-fast-start.patch` | waitforx checks for the X server every 50 ms rather than every second |
| `wallpapers.list` | The wallpapers each distribution offers in its settings, fetched like its own |

`CascadiaResources.build.items` deploys `bundle/` to `EnhancedSession\`
beside the executable. If it's missing, and on ARM64, there's no Advanced
session.

## Wallpapers

Distributions' wallpapers carry their trademarks, so none is shipped. Each
one in `looks.list` is fetched from the distribution's own source the first
time its desktop starts, and kept only if it matches the SHA-256 there;
`build-runtime.sh` pins the hash of any URL given without one. Until then, and
without a network, the desktop shows the look's colour. Ubuntu's comes out of
the `ubuntu-wallpapers` package: the light and dark ones that
`ubuntu-settings` sets (a look named `<id>-<VERSION_ID>`, such as
`ubuntu-24.04`, is used before `<id>`). The wallpaper appears as soon as it
arrives, without waiting for the next session. Ubuntu's, Fedora's and
openSUSE's are filled in so far: add the others' URLs, fixed to a commit where
the host allows it, with `-` for the hash.

## Showing the desktop

GNOME 50 is Wayland only. It runs headless, and GNOME's own Remote Desktop
server (`gnome-remote-desktop` in its headless mode) shows it:
`namespace_setup` starts the session as the user, and
`layers/gnome/session.sh` starts what `gnome-session` would through systemd
(which isn't there): PipeWire, GNOME Shell, the settings daemons that matter
on a remote screen, the keyring, and the server. The server makes a monitor
the size of the window that connects. Its login is the user and Terminal's
one-time secret as the password (`credentials.ini` in the session's own
runtime folder, never the home), over CredSSP, which it requires; Terminal
gives the RDP control the password (`ClearTextPassword`), or Remote Desktop
Connection an encrypted one. A small Shell extension (`wt-session`) hides
GNOME's screen-sharing indicators, which are for someone watching a screen;
here the connection is the screen.

GNOME Shell and its applications draw on the CPU (llvmpipe) by default: on
WSL's GPU each frame is drawn faster, but then has to be read back off the
GPU, through WSL's translation to DirectX, for the Remote Desktop server to
send, which for a desktop's mostly 2D work costs more than it saves.
Creating `~/.config/windows-terminal-desktop/gpu-rendering` draws on the GPU
instead, through Mesa's DirectX driver (`d3d12`) as WSLg's applications do,
where `startwm.sh` finds one that works. The session's log says which, as
"Nexus Terminal: drawing on ...". If the shell doesn't start on the GPU,
it's started on the CPU, and that's remembered (`gpu-failed`) until WSL's GPU
driver changes. Animations are off (the gnome layer's
`00-windows-terminal`), which keeps the picture the server has to send
still; the user can turn them on in Settings > Accessibility.

GNOME's Remote Desktop server encodes the picture on the CPU: its hardware
encoders (NVIDIA's NVENC, and VA-API through Vulkan) need EGL on a GPU with
a DRM render node, which WSL's GPU (`/dev/dxg`) isn't.

## The boot splash

While the desktop starts, the pane shows the distribution's own boot splash
rather than text, until the desktop has laid itself out. Meanwhile the RDP
window is kept out of sight, at the pane's size, so the desktop does all its
resizing and arranging before it's seen: after logging in, it asks
`control.js` (`settled`) until the monitor is the window's size, the
wallpaper's drawn, Ubuntu's dock and desktop icons are in place and nothing
has moved for half a second, then tells Terminal (`DesktopReadyEvent`). A
desktop that doesn't answer is shown as before; one that never settles,
after 10 seconds. `EnhancedSession.log` says how long it took. `splash` in
the helper script finds the splash, as the probe that every click starts
with:

- Plymouth's theme, where the distribution has Plymouth and its theme is a
  `two-step` one (Ubuntu's `bgrt` and `spinner`, Fedora's, RHEL's): its
  background colour, its watermark, the firmware logo's fallback (Ubuntu's
  emblem: a VM has no firmware logo), and its spinner's frames, each where
  Plymouth puts it (the emblem centred 38.2% down, the spinner centred on
  its alignment point, the watermark by its alignment, which keeps it whole
  on screen) and the
  spinner at Plymouth's pace (all its frames in two seconds), and at
  Plymouth's size: 1 or 2 of the monitor's pixels to each of theirs, by its
  physical size and resolution as Plymouth decides (`get_device_scale`), not
  by Windows' scale. A `script` theme (Debian's) can't be drawn, and is
  skipped.
- Else the distribution's own, which Terminal brings with the desktops as
  `bundle/splash-<ID>.txt` (`ID` from `/etc/os-release`), made from the
  distribution's own packages, fetched from its own repositories and only
  unpacked:
  - Ubuntu's (`build-runtime.sh`, from Ubuntu 26.04's
    `plymouth-theme-spinner`): its default theme without a firmware logo,
    Ubuntu's emblem, its spinner and the wordmark.
  - Fedora's, AlmaLinux's, Rocky Linux's, CentOS Stream's, Oracle Linux's,
    and openSUSE Tumbleweed's and Leap's (`build-splashes.py`):
    their Plymouth theme where it's a `two-step` one, from
    `plymouth-theme-spinner` and the distribution's logos or branding package
    (its watermark), as Plymouth draws it in a VM. Where that leaves nothing
    of the distribution's on screen, its logo goes where the firmware's would.
  - Debian's: its own Plymouth theme, Debian 13's Ceratopsian, from
    `desktop-base`. It's a `script` theme, drawn as its script draws it
    (`splash-sprite` lines: the frill and its glow scaled into the
    bottom-right corner, the wordmark bottom-left, on its slate blue), with
    no spinner, as on its own boot.
  - Kali's and eLxr's (`script` themes not drawn yet) and Arch Linux's (no
    theme): the logo `LOGO` in its os-release names, on black, with the
    spinner of its own Plymouth. Azure Linux's: its theme or
    its logo, whichever its packages have.
  - Those whose desktop isn't GNOME (see the table at the top) only show
    theirs once `/etc/windows-terminal/desktop` gives them one.
  - SUSE Linux Enterprise's and Red Hat Enterprise Linux's need a
    subscription to fetch: `build-splashes.py` builds them given their
    repository (`SLES_REPO`, `RHEL_REPO` and `RHEL_APPSTREAM_REPO`).

  `build-runtime.sh` runs `build-splashes.py`, which also runs by itself
  (`--only <ID>,...` for some) to refresh them; a distribution whose
  repository can't be reached is skipped, with a warning. Its repositories'
  URLs name releases, which age: see `DISTROS` at its top.
- Else the logo `LOGO` in `/etc/os-release` names (or `<ID>-logo`), a PNG in
  `/usr/share/pixmaps` or the `hicolor` icons, on black, with Terminal's own
  spinner. WSL's distributions seldom have Plymouth, so this is the usual one.
- Else black, with Terminal's spinner.

Nothing is drawn for it: the images are the distributions' own, and carry
their trademarks, which their own guidelines govern.

## Drag and drop

Files dragged between Windows and the desktop, both ways. RDP has no drag and
drop for a whole desktop, so the desktop's window (`HostSource` in
`WslEnhancedSession.cpp`) and `control.js` do it between them, over
`control.js`'s port, with the login's secret.

- **In from Windows.** The window takes the drop and sends the files (a path
  on a Windows drive, or in this distribution through `\\wsl.localhost`)
  and where they were dropped, and `control.js` puts them by what's there:
  - a folder, in a Files window or on Ubuntu's desktop icons (Home
    included): they're copied into it;
  - elsewhere in a Files window: into the folder it shows;
  - elsewhere on the desktop: to the Desktop folder;
  - a terminal: their paths are typed, quoted, as a WSL tab does;
  - anything else (another app, the panel or dock), or a Files window whose
    folder Files doesn't say: nothing's copied, and the drop is turned down,
    as Windows does on something that doesn't take files.

  Copies are Files' own, with its progress and undo. Which folder a drop is
  on comes from the app's accessibility (AT-SPI, as screen readers use):
  `wt-drop-target`, written into the stack like `control.js`, asks the app
  what's at that point. It can't be a drag in the desktop, as drag and drop
  doesn't work in a desktop shown this way, even between its own windows.
  Network shares, other distributions' files and things that aren't files
  (an attachment dragged from a mail) aren't taken. Each drop goes in
  GNOME's log (`stacks/*/state/session.log`, as "Nexus Terminal: drop").
- **Out to Windows.** When the left button, pressed in the desktop, is held
  outside its window, the window asks whether files are being dragged there
  (Mutter keeps a drag's offer as its drag-and-drop selection). If they
  are, the drag is cancelled in the desktop and carried on as a Windows
  drag of the same files, which drops wherever the button's let go:
  Explorer (a folder in it, too), the Windows desktop, any app. Files on a Windows drive go as
  themselves; files in the distribution (homes, `/tmp`, `/mnt`) as
  `\\wsl.localhost\<distribution>\...`. The desktop's own files (`/usr`
  and the like, which aren't the distribution's) don't go.

- **Hover.** Where the desktop doesn't get the mouse itself (its window
  isn't the active one, or a drag from Windows is over it, which has the
  mouse), the window sends where the pointer is (`hover`) and `control.js`
  puts the desktop's pointer there. So what's under it is highlighted as it
  is under the mouse: the folder files are about to be dropped in, say.

Copying and pasting files works too, through RDP's clipboard, which GNOME's
Remote Desktop server shares files over.

## At run time

`start-bundled` in `WslEnhancedSession.cpp` asks for any layer of the
desktop that isn't there yet, and Terminal pipes it into the distribution,
where it unpacks to
`/var/lib/windows-terminal/enhanced-session/layers/<name>-<version>` (readable
only by root). What the desktop writes (its TLS key, the login secret) goes to
`stacks/`, and fetched wallpapers to `wallpapers/`. Layers Terminal no longer
carries are deleted when the desktop next starts. To undo it all, delete
`/var/lib/windows-terminal` in the distribution while no session is running.

The desktop runs in a private mount namespace whose root is the stacked
layers, so nothing is mounted where the distribution can see it. The
namespace has the distribution's accounts, `/home`, `/root`, `/mnt` and
`/tmp`, and the whole distribution at `/host`.

The session is the layer's real desktop, on a system bus of its own. Its
terminals open in the distribution through `wt-host`, and the distribution's
applications are added to its menu the same way. Its file manager and shell
are the runtime's own.

The look (dark or light, colour, wallpaper) is applied once per user and
desktop, under `~/.config/windows-terminal-desktop/applied`, so the user's own
changes stay. Deleting that folder applies it again.

## Terminal's menu bar in GNOME

In a bundled GNOME desktop, Edit acts on the window with the keyboard there:
Copy, Paste, Find and Select all on any app (Ctrl+Shift and the letter in a
terminal, Ctrl and the letter elsewhere); Web search on whatever's selected.
View > Zoom, with a terminal there, presses the terminal's own zoom keys
and nothing more: Ctrl and the keypad's + or -, which VTE (Ptyxis'
terminal) takes itself and zooms with, as Ptyxis' zoom buttons do, without
resizing the window. (Ptyxis' own zoom shortcuts, Ctrl+= and so on, also
fit the window to the text.) Reset zooms out as far as there is, then back
in to the usual size, as VTE has no key for that. Ptyxis' own shortcuts
are taken over the same way: while a terminal has the keyboard, the shell
grabs Ctrl+0, Ctrl+=, Ctrl+plus and Ctrl+minus (`control.js`) and zooms as
View > Zoom does, so the window stays its size. Undo, Cut and
Delete use an app's own shortcuts, but in a terminal its shell makes them,
on the command line, as in a WSL tab: the selected text is found in the line
(the copy nearest the cursor) and cut, deleted, or pasted over. And the
desktop's terminals start like a WSL tab, so `nano` is Terminal's while
View > Context menu is on.

The AI assistant's `wsl_enhanced_session` tool uses the same channel
(`agent` commands, protocol 2.6's `RunEnhancedSessionCommand`): a
screenshot of the desktop (GNOME Shell's own), its windows, and a virtual
pointer and keyboard of the shell's to click, drag, scroll, type and press
keys with, as a person at the desktop would; it can also launch an app in
the desktop, and focus or close a window. Places cross as fractions of the
screen. None of this asks the user anything; starting a desktop doesn't
either (it's the monitor button's own start), but ending one shows the
button's confirmation.

None of it is in the layers. As the desktop starts, `install_desktop_control`
(in `WslEnhancedSession.cpp`) writes into the stack's own layer:

| File | What it is |
| --- | --- |
| `control.js` | Beside `wt-session`'s `extension.js`, which imports it: listens on 127.0.0.1 at the desktop's port + 1000 (WSL forwards it to Windows), for Terminal's commands with the session's secret |
| `/usr/local/libexec/wt-terminal-shell` | What Ptyxis runs: `wt-host`, with Terminal's shell support and nano (`wt-te-*.sh` beside its nano), plus the shell's half of Cut, Delete, Undo and Paste over a selection (`wt-te-desktop-*.sh`, from `DesktopEditIntegration.h`) |
| `/etc/dconf/db/local.d/50-windows-terminal-shell` | Points Ptyxis' profile at that |
| `/usr/share/wt-desktop/startwm.sh`, `gnome.sh` | The session scripts (`src/startwm.sh`, `layers/gnome/session.sh`), over the layers' copies, so changes to them need only a new Terminal. Keep `session_startwm_sh` and `session_gnome_sh` in `WslEnhancedSession.cpp` the same as these files |

## The window

The desktop's window is cut to the shape of Terminal's (`WtForm.UpdateRegion`):
Windows 11's rounded corners and the window's border are left to Terminal's
own window, where the mirror fills them in, except while it's maximized or
full screen. The session is asked for at the window's size rounded up to even
(RDP wants even sizes), with the control that pixel bigger than the window,
so an odd-sized pane has no black line down its edge. The session follows
the window as it's resized (GNOME's server takes the protocol's dynamic
resolution, Display Control), during a drag too, every 200ms, and one size
at a time: the next isn't asked for until the server says it has the last,
so changes never queue up; the picture stretches meanwhile. Its physical
size goes with it, in millimetres from the window's DPI. Remote Desktop
Connection, the fallback, resizes the session the same way
(`dynamic resolution:i:1`). Closing hides the window
before the control disconnects, so nothing's left where Terminal's was.

With the menu bar hidden (when tabs take their content's colour), the tab of
a pane showing a desktop takes the colour of GNOME's top bar, which
`control.js` reports (`panel`) once the desktop's up (the boot splash's colour
until then, the first time), and gives it back with the terminal. With the menu bar shown, the tab
looks as any other. A colour picked for the tab still wins.

`Terminal.ToggleEnhancedSession` (`toggleEnhancedSession`, Ctrl+Alt+Shift+D
by default) is the monitor button. While the desktop has the keyboard, the
window's keyboard hook keeps that key from it and passes it back to Terminal
(`ToggleSessionEvent`), as it does Alt+Enter.

## Licences

The layers' packages keep their licences in `usr/share/doc/*/copyright`.
Many are GPL, as is BusyBox: anyone distributing a build that includes these
files takes on the source-availability terms for them. All of it comes from
Ubuntu's archive (26.04, resolute), apart from `wt-host` and the configuration
that `build-runtime.sh` and `layers/*/setup.sh` write.
