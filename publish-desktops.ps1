# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# Publishes the desktops (bundle\) and their source on GitHub, from Windows,
# in one command, after build-desktops.ps1: run it from PowerShell.
#
#   powershell -ExecutionPolicy Bypass -File res\enhanced-session\publish-desktops.ps1
#
# It runs publish-desktops.sh (which says what it publishes, and where) in the
# build distribution, NexusTerminal-Build, with the GitHub CLI and OpenSSL put
# in it, and the CLI signed in to GitHub the first time (it shows a code to
# enter at github.com/login/device; the account must be able to publish to
# eichenbaum-ltd).
#
#   -NewKey   the first time only: makes the signing key, in the build
#             distribution at /root/.config/nexus-desktops/signing-key.pem.
#             A copy goes on your Desktop: move it somewhere safe. It's lost with the build
#             distribution, and Terminal only accepts desktops signed with the
#             key it was built with.
#
# The output goes to publish.log beside this script as well as the screen.

[CmdletBinding()]
param(
    [switch]$NewKey
)

$ErrorActionPreference = 'Stop'
$env:WSL_UTF8 = '1'
$name = 'NexusTerminal-Build'
$work = '/var/tmp/nexus-build'
$key = '/root/.config/nexus-desktops/signing-key.pem'
$here = $PSScriptRoot
$log = Join-Path $here 'publish.log'

function Invoke-Build([string[]]$Arguments) {
    # -e: run as given, not through a shell that would split it again.
    & wsl.exe -d $name -u root -e @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "the build distribution failed (exit code $LASTEXITCODE): wsl -d $name -u root $($Arguments -join ' ')"
    }
}

$registered = @(& wsl.exe --list --quiet) | ForEach-Object { $_.Trim() } | Where-Object { $_ -eq $name }
if (-not $registered) {
    throw "there's no ${name}: build the desktops first (build-desktops.ps1)"
}

Write-Host 'Checking the publishing tools...'
Invoke-Build @('sh', '-c', "command -v gh >/dev/null && command -v openssl >/dev/null || { apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq gh openssl; }")

# Signed in to GitHub: the first time, in this window. (Its messages go to
# stderr, which Windows PowerShell takes for an error, and stops, unless
# it's told to carry on.)
$ErrorActionPreference = 'Continue'
& wsl.exe -d $name -u root -e gh auth status --hostname github.com *> $null
$signedIn = $LASTEXITCODE -eq 0
$ErrorActionPreference = 'Stop'
if (-not $signedIn) {
    Write-Host 'Signing the GitHub CLI in (once): follow what it says.'
    $ErrorActionPreference = 'Continue'
    & wsl.exe -d $name -u root -e gh auth login --hostname github.com --git-protocol https --web
    $signedIn = $LASTEXITCODE -eq 0
    $ErrorActionPreference = 'Stop'
    if (-not $signedIn) {
        throw "signing in to GitHub failed"
    }
}

$linuxHere = "$(& wsl.exe -d $name -u root -e wslpath -a ($here -replace '\\', '/'))".Trim()
if ($LASTEXITCODE -ne 0 -or -not $linuxHere) {
    throw "couldn't find $here from $name"
}

$arguments = @('./publish-desktops.sh', $work)
if ($NewKey) {
    $arguments += '--new-key'
}

Write-Host "Publishing (the first time uploads about 5 GB; the output is in $log)..."
# Its warnings (on stderr) as plain lines: Windows PowerShell would take
# them for errors, and stop.
$ErrorActionPreference = 'Continue'
& wsl.exe -d $name -u root --cd $linuxHere @arguments 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log
$code = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
if ($code -ne 0) {
    throw "publishing failed (exit code $code); see $log. Run it again to carry on: what's uploaded is kept."
}

if ($NewKey) {
    # A copy on the Desktop, to be moved somewhere safe: copied by the build
    # distribution itself, byte for byte (PowerShell's > would re-encode it).
    $copy = Join-Path ([Environment]::GetFolderPath('Desktop')) 'nexus-desktops-signing-key.pem'
    $linuxCopy = "$(& wsl.exe -d $name -u root -e wslpath -a ($copy -replace '\\', '/'))".Trim()
    Invoke-Build @('cp', $key, $linuxCopy)
    Write-Host ''
    Write-Host "The signing key is copied to $copy."
    Write-Host 'Move it somewhere safe, off this machine (a password manager, or a USB stick), and delete it from the Desktop.'
    Write-Host 'Anyone with it can sign desktops your Terminal will accept; without it, you can''t publish new ones.'
}
