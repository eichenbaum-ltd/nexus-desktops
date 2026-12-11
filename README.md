# nexus-desktops

The Linux desktops that [Nexus Terminal](https://github.com/eichenbaum-ltd) opens in
a WSL 2 distribution with its Enhanced session: GNOME (Ubuntu's, Fedora's, Red Hat's
and SUSE's looks), Xfce and Cinnamon, built from Ubuntu 26.04 and shown over Remote
Desktop. Terminal downloads them from this repository's releases the first time a
desktop is opened, so nothing needs installing in the distribution.

This repository holds how they're built; the releases hold what's built.

## What's here

| | |
| --- | --- |
| `build-runtime.sh` | Builds every layer, in a Debian build distribution (`build-desktops.ps1` runs it from Windows) |
| `layers/<name>/` | Each layer: its `packages`, its `parent`, and its `setup.sh` and `session.sh` |
| `src/` | What goes into the desktops: the session scripts, `wt-host`, xrdp's patches, themes |
| `build-splashes.py` | The distributions' boot splashes, shown while a desktop starts |
| `collect-sources.sh` | Fetches the source of everything in the desktops, for publishing beside them |
| `publish-desktops.sh` | Publishes a build as releases, signed (`publish-desktops.ps1` runs it from Windows) |
| `BUILDING.md` | How the desktops work and are built, in detail |

## The releases

| Release | What's in it |
| --- | --- |
| `layer-<name>-<version>` | A layer (`<name>-x86_64.tar.zst.NN`) and the source of everything it adds (`<name>-source.tar.NN`) |
| `tools-<hash>` | Static BusyBox and zstd, which unpack the layers, and their source |
| `splashes-<hash>` | The boot splashes, and `splashes.list`: which packages each one's pictures came from |
| `desktops-<date>-<hash>` | `manifest.json`: every file above, with its size and SHA-256 |
| `compat` | `compat.json`: which manifest each Terminal uses |

`manifest.json` and `compat.json` are signed (`.sig`), and Terminal checks every file
against them, so only builds published with Eichenbaum Limited's key are used.

## Source code

The desktops are made of free software, mostly Ubuntu's packages. The source of every
package in a layer is in that layer's release (`<name>-source.tar.*`, with the list of
what's in it), with xrdp's and xorgxrdp's source and our patches to them, and Kali's
theme's source. Their licences are their own; this repository's own files are under
the MIT licence (`LICENSE`), except `src/Mint-Y-Yaru.zip`, a recolouring of Linux
Mint's Mint-Y theme, which is under Mint-Y's GPL-3.0
([its source](https://github.com/adinmaccabee/Mint-Y-Yaru)).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).
