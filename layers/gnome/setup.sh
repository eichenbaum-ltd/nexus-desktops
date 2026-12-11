#!/bin/bash
# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
# GNOME: terminals open in the user's distribution, no lock screen or welcome
# tour, and no remote-desktop indicator for the session's own connection.
# Argument: the layer's root, mounted over the layers below it.
set -euo pipefail
root=$1

mkdir -p "$root/etc/dconf/profile" "$root/etc/dconf/db/local.d"
printf 'user-db:user\nsystem-db:local\n' >"$root/etc/dconf/profile/user"
cat >"$root/etc/dconf/db/local.d/00-windows-terminal" <<'DCONF'
# Terminals open in the user's distribution: Ptyxis, Ubuntu's, through its
# default profile.
[org/gnome/Ptyxis]
default-profile-uuid='77696e646f77737465726d696e616c00'
profile-uuids=['77696e646f77737465726d696e616c00']

[org/gnome/Ptyxis/Profiles/77696e646f77737465726d696e616c00]
label='Nexus Terminal'
use-custom-command=true
custom-command='/usr/local/bin/wt-host'
# GNOME's own colours: Ubuntu's Ptyxis package defaults every profile to its
# aubergine 'Ubuntu' palette, which the Ubuntu layer puts back (10-ubuntu).
palette='gnome'

[org/gnome/desktop/session]
idle-delay=uint32 0

[org/gnome/desktop/screensaver]
lock-enabled=false

[org/gnome/desktop/lockdown]
disable-lock-screen=true

[org/gnome/desktop/interface]
enable-animations=false

# Ubuntu's dock (ubuntu-settings), with Mozilla's IDs for Firefox and
# Thunderbird (see wt-mozilla) and without App Center, a snap.
[org/gnome/shell]
welcome-dialog-last-shown-version='999'
enabled-extensions=['wt-session@windows-terminal']
favorite-apps=['org.mozilla.firefox.desktop', 'org.mozilla.thunderbird.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Rhythmbox3.desktop', 'libreoffice-writer.desktop', 'org.gnome.Yelp.desktop']

[org/freedesktop/tracker/miner/files]
index-recursive-directories=@as []
index-single-directories=@as []
enable-monitors=false
DCONF
chroot "$root" dconf update

# GNOME's remote-desktop indicators are for someone else watching the screen;
# here the remote desktop is the screen.
extension=$root/usr/share/gnome-shell/extensions/wt-session@windows-terminal
mkdir -p "$extension"
shell_version=$(chroot "$root" gnome-shell --version | awk '{ split($3, v, "."); print v[1] }')
cat >"$extension/metadata.json" <<METADATA
{
  "uuid": "wt-session@windows-terminal",
  "name": "Nexus Terminal desktop",
  "description": "Hides the remote-desktop indicator of the desktop Nexus Terminal shows, keeps its app grid filled as it resizes, keeps Show Apps shut on a screen too small for it, and makes Log Out end the session.",
  "shell-version": ["$shell_version"]
}
METADATA
cat >"$extension/extension.js" <<'EXTENSION'
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as IconGrid from 'resource:///org/gnome/shell/ui/iconGrid.js';
import * as OverviewControls from 'resource:///org/gnome/shell/ui/overviewControls.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

// Log Out, which GNOME asks gnome-session for over D-Bus. gnome-session isn't
// here (session.sh starts the session piece by piece), so without this Log
// Out did nothing. Only Logout is answered: Power Off and Restart stay
// hidden, as their Can* calls still fail.
const SessionManagerXml = `<node>
  <interface name="org.gnome.SessionManager">
    <method name="Logout">
      <arg type="u" direction="in" name="mode"/>
    </method>
  </interface>
</node>`;

const DialogPath = '/org/gnome/SessionManager/EndSessionDialog';
const DialogIface = 'org.gnome.SessionManager.EndSessionDialog';

// GNOME's own end-session dialog (the shell's), as gnome-session shows it:
// Log Out confirms, Cancel or Escape doesn't, and it confirms by itself after
// a minute.
const LogoutDialogType = 0;
const LogoutDialogSeconds = 60;

// Ending the shell ends the session: session.sh stops the Remote Desktop
// server with it, the window in Terminal closes, and Terminal puts the
// terminal back.
function endSession() {
    GLib.idle_add(GLib.PRIORITY_DEFAULT, () => {
        global.context.terminate();
        return GLib.SOURCE_REMOVE;
    });
}

class SessionManager {
    constructor() {
        this._confirmed = 0;
        this._dbus = Gio.DBusExportedObject.wrapJSObject(SessionManagerXml, this);
        this._dbus.export(Gio.DBus.session, '/org/gnome/SessionManager');
        this._name = Gio.bus_own_name_on_connection(Gio.DBus.session,
            'org.gnome.SessionManager', Gio.BusNameOwnerFlags.NONE, null, null);
    }

    // 0 asks first; 1 (no confirmation) and 2 (forced) don't.
    Logout(mode) {
        if (mode !== 0) {
            endSession();
            return;
        }
        if (!this._confirmed) {
            this._confirmed = Gio.DBus.session.signal_subscribe(null, DialogIface,
                'ConfirmedLogout', DialogPath, null, Gio.DBusSignalFlags.NONE,
                () => endSession());
        }
        Gio.DBus.session.call('org.gnome.Shell', DialogPath, DialogIface, 'Open',
            new GLib.Variant('(uuuao)', [LogoutDialogType, 0, LogoutDialogSeconds, []]),
            null, Gio.DBusCallFlags.NONE, -1, null, (connection, result) => {
                try {
                    connection.call_finish(result);
                } catch (e) {
                    // No dialog to ask with: the click is the confirmation.
                    logError(e, 'Nexus Terminal: no end-session dialog');
                    endSession();
                }
            });
    }

    destroy() {
        if (this._confirmed)
            Gio.DBus.session.signal_unsubscribe(this._confirmed);
        this._confirmed = 0;
        if (this._name)
            Gio.bus_unown_name(this._name);
        this._name = 0;
        this._dbus.unexport();
    }
}

// GNOME's screen-sharing pill (whose stop button would end the connection)
// and quick-settings indicator, kept hidden while enabled.
//
// And the app grid, given room back when the screen grows: GNOME moves apps
// to the next page when a page shrinks but never back when it grows, and in
// a resizable pane the screen does both, leaving one row a page. Its pages
// are put right when the grid's shape changes (IconGrid._setGridMode, which
// its layout calls as the screen's size changes), but never during that
// layout: moving icons between pages adds and deletes pages, and doing it
// while the grid was being laid out (the old way, from inside
// IconGridLayout._updatePages) could crash the shell - and with it the
// session - as Show Apps opened. (GNOME 46 on doesn't call _updatePages at
// all, so that way it mostly did nothing.) It's done just before the next
// frame is drawn instead, once.

// The pages of `layout` (an IconGridLayout) filled in order, as many icons
// on each as its shape now takes: overflow moved on, gaps filled from the
// pages after. Uses the layout's own moves, which keep its pages and their
// indicators right.
function repackPages(layout) {
    const pages = layout._pages;
    const perPage = layout.columnsPerPage * layout.rowsPerPage;
    if (!Array.isArray(pages) || !(perPage > 0) ||
        typeof layout._relocateSurplusItems !== 'function' ||
        typeof layout._fillItemVacancies !== 'function')
        return;
    const shape = () => layout._pages.map(page => page.visibleChildren?.length ?? 0).join(',');
    // Each pass moves icons a page along; a few dozen is more pages than
    // there are.
    for (let pass = 0; pass < 64; pass++) {
        const before = shape();
        for (let i = 0; i < layout._pages.length; i++)
            layout._relocateSurplusItems(i);
        if (!layout.allowIncompletePages) {
            for (let i = 0; i < layout._pages.length - 1; i++)
                layout._fillItemVacancies(i);
        }
        if (shape() === before)
            break;
    }
    layout.layout_changed();
}

// Show Apps, kept shut on a screen too small for it: opening the app grid on
// a desktop the size of a short pane took GNOME Shell down, and the session
// with it. Every way in does nothing there (the dash's and the dock's
// buttons, Super pressed twice, a swipe), with nothing shown to say so; the
// screen shrinking with it open goes straight back to the windows. The
// smallest screen it opens on:
const MinAppGridWidth = 800;
const MinAppGridHeight = 600;

function screenTooSmallForApps() {
    const monitor = Main.layoutManager.primaryMonitor;
    return !!monitor && (monitor.width < MinAppGridWidth || monitor.height < MinAppGridHeight);
}

// Show Apps buttons elsewhere (the Ubuntu dock's), left off rather than
// pressed with nothing open.
function uncheckOtherShowAppsButtons() {
    try {
        const own = Main.overview.dash?.showAppsButton;
        const actors = [Main.uiGroup];
        while (actors.length) {
            const actor = actors.pop();
            const button = actor.toggleButton;
            if (button && button !== own && button.checked &&
                /ShowApps/i.test(actor.constructor?.name ?? ''))
                button.checked = false;
            actors.push(...actor.get_children());
        }
    } catch (e) {
        logError(e, 'Nexus Terminal: Show Apps buttons');
    }
}

// Puts the guards in; returns what takes them out again.
function guardAppGrid() {
    const {ControlsState} = OverviewControls;
    const overview = Main.overview;
    const controls = overview._overview?.controls;
    const restore = [];
    const patch = (object, name, wrap) => {
        const original = object?.[name];
        if (typeof original !== 'function')
            return;
        const own = Object.prototype.hasOwnProperty.call(object, name);
        object[name] = wrap(original);
        restore.push(() => {
            if (own)
                object[name] = original;
            else
                delete object[name];
        });
    };

    // Main.overview.showApps() and the dock's button, from the desktop.
    patch(overview, 'show', show => function (state, ...rest) {
        if (state === ControlsState.APP_GRID && screenTooSmallForApps()) {
            uncheckOtherShowAppsButtons();
            return;
        }
        return show.call(this, state, ...rest);
    });

    if (controls) {
        // The dash's button (and the dock's, in the overview): unpressed
        // again, which keeps the windows showing.
        patch(controls, '_onShowAppsButtonToggled', toggled => function () {
            if (!this._ignoreShowAppsButtonToggle &&
                this.dash.showAppsButton.checked && screenTooSmallForApps()) {
                this.dash.showAppsButton.checked = false;
                uncheckOtherShowAppsButtons();
                return;
            }
            return toggled.call(this);
        });
        // Super pressed again in the overview.
        patch(controls, '_shiftState', shiftState => function (direction) {
            if (direction === Meta.MotionDirection.UP && screenTooSmallForApps()) {
                const {finalState} = this._stateAdjustment.getStateTransitionParams();
                if (finalState >= ControlsState.WINDOW_PICKER)
                    return;
            }
            return shiftState.call(this, direction);
        });
        // A swipe: no further than the windows.
        patch(controls, 'gestureProgress', progress => function (value, ...rest) {
            if (screenTooSmallForApps())
                value = Math.min(value, ControlsState.WINDOW_PICKER);
            return progress.call(this, value, ...rest);
        });
        patch(controls, 'gestureEnd', end => function (target, ...rest) {
            if (screenTooSmallForApps())
                target = Math.min(target, ControlsState.WINDOW_PICKER);
            return end.call(this, target, ...rest);
        });

        // The screen shrinking with the app grid open (or opening): back to
        // the windows at once, not eased there, which would lay the grid out
        // at the small size on the way.
        const monitorsId = Main.layoutManager.connect('monitors-changed', () => {
            const adjustment = controls._stateAdjustment;
            if (!adjustment || !screenTooSmallForApps())
                return;
            const {finalState} = adjustment.getStateTransitionParams();
            if (adjustment.value <= ControlsState.WINDOW_PICKER &&
                finalState <= ControlsState.WINDOW_PICKER)
                return;
            try {
                adjustment.remove_transition('value');
                adjustment.value = ControlsState.WINDOW_PICKER;
                controls._ignoreShowAppsButtonToggle = true;
                controls.dash.showAppsButton.checked = false;
            } catch (e) {
                logError(e, 'Nexus Terminal: closing the app grid');
            } finally {
                controls._ignoreShowAppsButtonToggle = false;
            }
            uncheckOtherShowAppsButtons();
        });
        restore.push(() => Main.layoutManager.disconnect(monitorsId));
    }

    return () => restore.reverse().forEach(undo => undo());
}

export default class WindowsTerminalSession extends Extension {
    enable() {
        this._sessionManager = new SessionManager();
        this._unguardAppGrid = guardAppGrid();

        this._hidden = [
            Main.panel.statusArea.screenSharing,
            Main.panel.statusArea.quickSettings?._remoteAccess,
        ].filter(Boolean).map(actor => {
            actor.hide();
            return [actor, actor.connect('notify::visible', () => actor.hide())];
        });

        // Layouts waiting to be repacked before the next frame.
        const waiting = new Set();
        let laterId = 0;
        const laters = global.compositor.get_laters();
        const repackSoon = layout => {
            if (!layout)
                return;
            waiting.add(layout);
            if (laterId)
                return;
            laterId = laters.add(Meta.LaterType.BEFORE_REDRAW, () => {
                laterId = 0;
                const layouts = [...waiting];
                waiting.clear();
                for (const each of layouts) {
                    try {
                        repackPages(each);
                    } catch (e) {
                        logError(e, 'Nexus Terminal: app grid');
                    }
                }
                return GLib.SOURCE_REMOVE;
            });
        };
        this._cancelRepack = () => {
            if (laterId)
                laters.remove(laterId);
            laterId = 0;
            waiting.clear();
        };

        const grid = IconGrid.IconGrid?.prototype;
        const setGridMode = grid?._setGridMode;
        if (typeof setGridMode === 'function') {
            this._setGridMode = setGridMode;
            grid._setGridMode = function (modeIndex) {
                const layout = this.layout_manager;
                const before = layout ? layout.columnsPerPage * layout.rowsPerPage : 0;
                setGridMode.call(this, modeIndex);
                if (layout && layout.columnsPerPage * layout.rowsPerPage !== before)
                    repackSoon(layout);
            };
        }

        // A shell whose own code still has the grid call this (as GNOME
        // before 46 did, and a distribution's patches might): what it does
        // happens as it always has; the repack after it, later.
        const layoutProto = IconGrid.IconGridLayout?.prototype;
        const updatePages = layoutProto?._updatePages;
        if (typeof updatePages === 'function') {
            this._updatePages = updatePages;
            layoutProto._updatePages = function () {
                updatePages.call(this);
                repackSoon(this);
            };
        }
    }

    disable() {
        this._unguardAppGrid?.();
        this._unguardAppGrid = null;
        this._sessionManager?.destroy();
        this._sessionManager = null;
        for (const [actor, handler] of this._hidden ?? [])
            actor.disconnect(handler);
        this._hidden = null;
        this._cancelRepack?.();
        this._cancelRepack = null;
        if (this._setGridMode)
            IconGrid.IconGrid.prototype._setGridMode = this._setGridMode;
        this._setGridMode = null;
        if (this._updatePages)
            IconGrid.IconGridLayout.prototype._updatePages = this._updatePages;
        this._updatePages = null;
    }
}
EXTENSION

# Ptyxis starts each shell through systemd-run --user --scope when it finds
# systemd-run, which fails with no systemd here ("Failed to connect to user
# scope bus"); without it, Ptyxis starts the shell itself. Nothing else in
# the desktop uses it.
rm -f "$root/usr/bin/systemd-run"

# GNOME's session is started piece by piece in session.sh (gnome-session
# needs systemd), so nothing in autostart runs; file indexing is off besides.
rm -f "$root"/etc/xdg/autostart/tracker-*.desktop "$root"/etc/xdg/autostart/geoclue-demo-agent.desktop

# Canonical's wallpapers, which GNOME's packages pull in on Ubuntu: they
# carry Ubuntu's trademarks, so they're fetched instead (see looks.list).
for package in $(chroot "$root" dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' 'ubuntu-wallpapers*' 2>/dev/null |
    awk '$1 == "ii" { print $2 }'); do
    chroot "$root" dpkg-query -L "$package" | while read -r path; do
        [ ! -f "$root$path" ] || rm -f "$root$path"
    done
done
