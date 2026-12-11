# Contributing

Fixes and additions are welcome: a package a desktop is missing, a theme that's wrong,
a new desktop layer, a fix to the build.

1. Fork this repository and make your change.
2. Build it: in Windows, with WSL 2, run
   `powershell -ExecutionPolicy Bypass -File build-desktops.ps1` (the first build takes
   about two hours; `-Layer <name>` rebuilds just that layer and those above it).
   `BUILDING.md` explains the layers, and how to try a build in Terminal.
3. Open a pull request saying what it changes and how you tried it.

Merged changes are built and published by the maintainers: Terminal only accepts
desktops signed with Eichenbaum Limited's key, so a pull request can't publish anything
by itself.

A new layer needs a `packages` list, a `parent`, and usually a `setup.sh` (run in the
layer as it's built) and a `session.sh` (run as its desktop starts); see the existing
layers. Packages come from Ubuntu's archive; anything from elsewhere needs its source
collected too (`collect-sources.sh`), as the GPL requires.

By contributing, you agree that your contribution is licensed under the MIT licence
(`LICENSE`).
