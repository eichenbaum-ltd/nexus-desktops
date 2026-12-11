#!/bin/sh
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# xrdp's login, through PAM (pam_exec with expose_authtok, in
# /etc/pam.d/xrdp-sesman): succeeds only for the user and the one-time secret
# that start_bundled in WslEnhancedSession.cpp made for this desktop, which
# Terminal sends as the password. Nothing else logs in: there's no login
# screen to type one into.
given=$(tr -d '\000')
read -r user token </var/lib/wt-enhanced-session/token || exit 1
[ -n "$token" ] && [ "$PAM_USER" = "$user" ] && [ "$given" = "$token" ]
