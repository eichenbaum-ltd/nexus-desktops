#!/bin/bash
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# Copies how the desktops are built (this folder, less what builds make) into
# github.com/$NEXUS_REPO's code, under the MIT licence, for anyone to read and
# send changes to: run as root in the build distribution, which
# publish-desktops.ps1 has signed in to GitHub.
#
#   sync-repository.sh <work folder> ["commit message"]
#
# This folder stays the original: the repository is made to match it (what's
# gone from here goes from there), with repo/'s LICENSE, README.md,
# CONTRIBUTING.md and .gitignore at its top, this folder's README.md as
# BUILDING.md, and each file's "All rights reserved" notice as the MIT
# licence's. A change someone sends to the repository is merged there, and
# then made here too, by hand.

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=${1:?usage: sync-repository.sh <work folder> ["commit message"]}
message=${2:-"Update from Nexus Terminal's source"}
repo=${NEXUS_REPO:-eichenbaum-ltd/nexus-desktops}
clone=$work/repository

for tool in gh git tar; do
    command -v "$tool" >/dev/null || { echo "no $tool: publish-desktops.ps1 installs it" >&2; exit 1; }
done
gh auth status --hostname github.com >/dev/null 2>&1 ||
    { echo "gh isn't signed in to GitHub: run publish-desktops.ps1 once" >&2; exit 1; }
gh auth setup-git --hostname github.com >/dev/null

if [ -d "$clone/.git" ]; then
    git -C "$clone" fetch --quiet origin
    git -C "$clone" reset --quiet --hard "origin/$(git -C "$clone" rev-parse --abbrev-ref HEAD)"
else
    rm -rf "$clone"
    gh repo clone "$repo" "$clone" -- --quiet
fi

# Commits as the signed-in GitHub account, by its private address.
login=$(gh api user --jq .login)
id=$(gh api user --jq .id)
git -C "$clone" config user.name "$login"
git -C "$clone" config user.email "$id+$login@users.noreply.github.com"

# Everything but .git, then this folder's files again: so what's gone from
# here goes from there.
find "$clone" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
tar -C "$here" --exclude=./bundle --exclude=./repo --exclude='./*.log' --exclude=./README.md -cf - . | tar -C "$clone" -xf -
cp "$here/repo/LICENSE" "$here/repo/README.md" "$here/repo/CONTRIBUTING.md" "$here/repo/.gitignore" "$clone/"
sed 's/^x64 builds of Nexus Terminal carry complete Linux desktops, so the monitor$/x64 builds of Nexus Terminal download complete Linux desktops (this repository'"'"'s releases), so the monitor/' \
    "$here/README.md" >"$clone/BUILDING.md"

# Each of our files' notice: the MIT licence's, as the repository has it.
grep -rlZ --exclude-dir=.git 'Copyright (c) Eichenbaum Limited\. All rights reserved\.' "$clone" |
    xargs -0 -r sed -i 's/Copyright (c) Eichenbaum Limited\. All rights reserved\./Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE)./'

git -C "$clone" add -A
if git -C "$clone" diff --cached --quiet; then
    echo "The repository's up to date: nothing to change."
    exit 0
fi
git -C "$clone" commit --quiet -m "$message"
git -C "$clone" push --quiet origin HEAD
echo "Pushed to https://github.com/$repo:"
git -C "$clone" show --stat --format='  %h %s' HEAD | tail -n +2 | tail -n 15
