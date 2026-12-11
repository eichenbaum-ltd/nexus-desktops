# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# shellcheck shell=sh
# Ubuntu's session: GNOME's (from the layer below) in Ubuntu's mode.
. /usr/share/wt-desktop/gnome.sh
XDG_CURRENT_DESKTOP=ubuntu:GNOME
DESKTOP_SESSION=ubuntu
GNOME_SHELL_SESSION_MODE=ubuntu
export XDG_CURRENT_DESKTOP DESKTOP_SESSION GNOME_SHELL_SESSION_MODE
