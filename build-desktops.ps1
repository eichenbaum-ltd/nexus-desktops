# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# Builds the desktops Enhanced session brings with it (bundle\), from Windows,
# in one command: run it from PowerShell, then rebuild Terminal.
#
#   powershell -ExecutionPolicy Bypass -File res\enhanced-session\build-desktops.ps1
#
# It keeps a WSL distribution of its own for building (NexusTerminal-Build,
# Debian), made the first time, with build-runtime.sh's tools in it, and a
# work folder in it (/var/tmp/nexus-build) that keeps the layers built so far:
# a run after the first rebuilds only what changed, in minutes, not hours.
# Deleting your own distributions leaves it alone; deleting it means the next
# run starts over (about two hours).
#
#   -Rebuild   builds every layer again, not only what changed.
#   -Layer x   rebuilds layer x and those above it (base, apps, gnome, ubuntu,
#              fedora, el, sle, xrdp, xfce, cinnamon; e.g. -Layer base after changing
#              looks.list, or -Layer xrdp after changing an xrdp patch).
#
# After a build, collect-sources.sh fetches the source of what's in the
# desktops (only what's new since the last run), for publishing beside them:
# into the build distribution's work folder, /var/tmp/nexus-build/sources.
#
# The output goes to build.log beside this script as well as the screen.

[CmdletBinding()]
param(
    [switch]$Rebuild,
    [string]$Layer
)

$ErrorActionPreference = 'Stop'
$env:WSL_UTF8 = '1'
$name = 'NexusTerminal-Build'
$work = '/var/tmp/nexus-build'
$here = $PSScriptRoot
$log = Join-Path $here 'build.log'
$tools = 'debootstrap gcc libc6-dev make git attr curl busybox-static python3 python3-pil libarchive-tools zstd gpgv xz-utils patch'

function Invoke-Build([string[]]$Arguments) {
    & wsl.exe -d $name -u root @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "the build distribution failed (exit code $LASTEXITCODE): wsl -d $name -u root $($Arguments -join ' ')"
    }
}

# The build distribution, made once.
$registered = @(& wsl.exe --list --quiet) | ForEach-Object { $_.Trim() } | Where-Object { $_ -eq $name }
if (-not $registered) {
    Write-Host "Making the build distribution, $name (once)..."
    & wsl.exe --install Debian --name $name --no-launch
    if ($LASTEXITCODE -ne 0) {
        throw "couldn't make $name (wsl --install Debian --name $name). Update WSL (wsl --update) and try again."
    }
}

# Its tools, each run: quick when they're there, and an update can't leave
# one missing.
Write-Host 'Checking the build tools...'
Invoke-Build @('sh', '-c', "command -v debootstrap >/dev/null && command -v bsdtar >/dev/null && command -v zstd >/dev/null && command -v gpgv >/dev/null && command -v xz >/dev/null && command -v patch >/dev/null && python3 -c 'import PIL' 2>/dev/null || { apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $tools; }")

# This folder, as the build distribution sees it.
$linuxHere = "$(& wsl.exe -d $name -u root wslpath -a ($here -replace '\\', '/'))".Trim()
if ($LASTEXITCODE -ne 0 -or -not $linuxHere) {
    throw "couldn't find $here from $name"
}

# A layer to rebuild: its mark goes, and build-runtime.sh rebuilds it and
# those above it.
if ($Layer) {
    if ($Layer -notmatch '^[a-z0-9]+$') {
        throw "no layer called '$Layer'"
    }
    Invoke-Build @('rm', '-f', "$work/layers/$Layer.done")
}

$environment = @('TMPDIR=/var/tmp')
if ($Rebuild) {
    $environment += 'REBUILD=1'
}

Write-Host "Building the desktops (the first time takes about two hours; the output is in $log)..."
Invoke-Build @('mkdir', '-p', $work)
# Its warnings (on stderr) as plain lines: Windows PowerShell would take
# them for errors, and stop.
$ErrorActionPreference = 'Continue'
& wsl.exe -d $name -u root --cd $linuxHere env @environment ./build-runtime.sh $work 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log
$code = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
if ($code -ne 0) {
    throw "the build failed (exit code $code); see $log"
}

Write-Host ''
Write-Host 'Collecting the source of what the desktops hold...'
$ErrorActionPreference = 'Continue'
& wsl.exe -d $name -u root --cd $linuxHere env @environment ./collect-sources.sh $work 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log -Append
$code = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
if ($code -ne 0) {
    throw "collecting the sources failed (exit code $code); see $log. The desktops themselves were built."
}

Write-Host ''
Write-Host 'Done: the desktops are in bundle\. Publish them with publish-desktops.ps1: Terminal downloads them from GitHub.'
