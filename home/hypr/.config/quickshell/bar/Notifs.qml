pragma Singleton
pragma ComponentBehavior: Bound

// The session's notification daemon (#90). It holds
// org.freedesktop.Notifications, keeps every notification until it is
// dismissed, and decides which ones pop up. NotifPopups shows the
// popups, NotifCenter the list, and the bar's bell the count.
//
// Over IPC (`qs -c bar ipc call notifs <function>`): `toggle` opens or
// closes the center on the focused monitor (Super+period), `dnd` says
// "true" or "false", `setDnd`/`toggleDnd` change it, `count` says how
// many are kept, `countSince` how many of those arrived since a time in ms
// since the epoch (the lock screen asks), `clear` dismisses all.
//
// What swaync's config did lives here: the rules (`ignored`,
// `forcedCritical`), the hooks it ran on an action (`hook`), its
// timeouts and its 2FA copy action.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications

Singleton {
    id: notifs

    // Entries, newest first.
    property var list: []
    // The last entry's `uid`.
    property int serial: 0
    readonly property var popups: list.filter(e => e.popup)
    readonly property int count: list.length
    property alias dnd: persist.dnd
    // The center is open: nothing pops up, since the list is in view.
    property bool centerOpen: false
    // A clock for the cards' "5m" ages, ticking only while there is
    // something to age.
    property date now: new Date()

    readonly property string home: Quickshell.env("HOME")

    // The center's open/close request, for shell.qml to place: on the
    // named screen, or "" for the focused one.
    signal toggleRequested(string screen)

    onCenterOpenChanged: {
        if (centerOpen)
            for (const e of list)
                e.popup = false;
    }

    onListChanged: keepTimes()

    onDndChanged: {
        if (dnd)
            for (const e of list)
                e.popup = false;
    }

    // Not tracked, so the server closes them at once (swaync's
    // "ignored"): Spotify announces every track.
    function ignored(n) {
        return /spotify/i.test(n.appName);
    }

    // Shown as critical, so the popup stays: a Steno recording must not
    // be missed.
    function forcedCritical(n) {
        return n.appName === "Steno" && /^Recording/.test(n.summary);
    }

    // What runs when a notification is activated, before its own
    // action: swaync's `run-on: action` scripts.
    function hook(e) {
        if (e.appName === "screenshot" && e.summary === "Screenshot saved")
            return [home + "/.local/bin/screenshot", "open", e.body];
        // A toast from a session on wonlab (notify.sh remote mode) names
        // its host and its pane there.
        if (e.appName === "Claude Code" && e.hints["claude-host"])
            return [home + "/.claude/hooks/notify.sh", "focus", "", "", e.hints["claude-host-tmux"] ?? "", e.hints["claude-host"]];
        if (e.appName === "Claude Code" || e.appName === "fish")
            return [home + "/.claude/hooks/notify.sh", "focus", e.hints["claude-window"] ?? "", e.hints["claude-tmux-socket"] ?? "", e.hints["claude-tmux"] ?? ""];
        // ome's alerts while he is here (notify.sh alert mode, ome#34).
        if (e.appName === "ome")
            return [home + "/.claude/hooks/notify.sh", "focus", "", "", "", "", e.hints["ome-url"] ?? ""];
        return null;
    }

    // Which group the center folds an entry into: its app, named by the
    // desktop entry it gives, else by its app name, as swaync grouped. A
    // critical one stays on its own, so it is never folded out of sight.
    function groupKey(e) {
        if (e.critical)
            return "";
        return e.hints["desktop-entry"] || e.appName;
    }

    // A one-time code in a message about one, for a Copy action.
    function otp(summary, body) {
        const text = (summary + " " + body).replace(/<[^>]*>/g, " ");
        if (!/(code|otp|verif|passcode|2fa|인증)/i.test(text))
            return "";
        const m = text.match(/\b(\d{4,8})\b/);
        return m ? m[1] : "";
    }

    // How long a popup stays, in ms; 0 stays until dismissed. Quickshell
    // documents expireTimeout as seconds, but it is the raw D-Bus value,
    // milliseconds (notification.cpp, updateProperties). 0 falls back to
    // the defaults as swaync did, rather than the spec's "never": apps
    // send it without meaning a sticky popup.
    function timeout(e) {
        if (e.critical)
            return 0;
        if (e.expireTimeout > 0)
            return e.expireTimeout;
        return e.urgency === NotificationUrgency.Low ? 3000 : 5000;
    }

    // "now", "5m", "3h", then the clock time, then the date.
    function ago(time) {
        const s = (now - time) / 1000;
        if (s < 60)
            return "now";
        if (s < 3600)
            return `${Math.floor(s / 60)}m`;
        if (s < 6 * 3600)
            return `${Math.floor(s / 3600)}h`;
        if (now.toDateString() === time.toDateString())
            return Qt.formatTime(time, "HH:mm");
        return Qt.formatDate(time, "MMM d");
    }

    // A click on the card is the "default" action. The hook runs first;
    // then the action, which closes the notification unless it is
    // resident. With no such action, the click dismisses it, as
    // swaync's did.
    function activate(e, id) {
        const cmd = hook(e);
        if (cmd)
            Quickshell.execDetached(cmd);
        if (id === "otp") {
            Quickshell.execDetached(["wl-copy", "--", e.otp]);
            e.n?.dismiss();
            return;
        }
        const action = e.n?.actions.find(a => a.identifier === id);
        if (action)
            action.invoke();
        else if (!e.resident)
            e.n?.dismiss();
    }

    function dismiss(e) {
        e.n?.dismiss();
    }

    // The summary over the body, as text: the body's markup tags dropped
    // and its entities read.
    function copy(e) {
        const body = e.body
            .replace(/<br\s*\/?>/gi, "\n")
            .replace(/<[^>]*>/g, "")
            .replace(/&lt;/g, "<")
            .replace(/&gt;/g, ">")
            .replace(/&quot;/g, '"')
            .replace(/&apos;/g, "'")
            .replace(/&#x([0-9a-f]+);/gi, (_, n) => String.fromCodePoint(parseInt(n, 16)))
            .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)))
            .replace(/&amp;/g, "&");
        const text = [e.summary, body].filter(part => part !== "").join("\n");
        if (text !== "")
            Quickshell.execDetached(["wl-copy", "--", text]);
    }

    function clear() {
        for (const e of list.slice())
            e.n?.dismiss();
    }

    // Leaves the list, then the object goes once no card draws it: an
    // exit animation can outlast the dismissal by any time, since it
    // stops while the center is unmapped (#90).
    function drop(e) {
        list = list.filter(x => x !== e);
        e.dropped = true;
    }

    // A reload hands the kept notifications back and each gets a new
    // entry, which keeps its card's age from the time saved here (#125).
    // They are read once, as the first entry back saves the list anew.
    property var keptTimes: ({})

    function keepTimes() {
        const times = {};
        for (const e of list)
            times[e.n.id] = e.time.getTime();
        persist.times = JSON.stringify(times);
    }

    PersistentProperties {
        id: persist
        reloadableId: "notifs"

        property bool dnd: false
        // Each kept notification's time in ms by its id, as text: a JS
        // object would stay with the engine of the reload before.
        property string times: "{}"

        onLoaded: notifs.keptTimes = JSON.parse(times)
    }

    Timer {
        running: notifs.list.length > 0
        repeat: true
        interval: 30000
        triggeredOnStart: true
        onTriggered: notifs.now = new Date()
    }

    NotificationServer {
        keepOnReload: true
        actionsSupported: true
        bodyMarkupSupported: true
        bodyHyperlinksSupported: true
        imageSupported: true
        persistenceSupported: true

        onNotification: n => {
            if (notifs.ignored(n))
                return;
            n.tracked = true;
            const props = {
                n: n,
                uid: ++notifs.serial
            };
            const kept = n.lastGeneration ? notifs.keptTimes[n.id] : undefined;
            if (kept !== undefined)
                props.time = new Date(kept);
            const e = entry.createObject(notifs, props);
            // A reload hands the old notifications back; they already
            // popped up once.
            e.popup = !n.lastGeneration && !notifs.dnd && !notifs.centerOpen;
            notifs.list = [e, ...notifs.list];
        }
    }

    IpcHandler {
        target: "notifs"

        function toggle(): void {
            notifs.toggleRequested("");
        }

        function count(): int {
            return notifs.count;
        }

        function countSince(time: real): int {
            return notifs.list.filter(e => !e.isTransient && e.time.getTime() >= time).length;
        }

        function dnd(): string {
            return notifs.dnd ? "true" : "false";
        }

        function setDnd(on: bool): void {
            notifs.dnd = on;
        }

        function toggleDnd(): void {
            notifs.dnd = !notifs.dnd;
        }

        function clear(): void {
            notifs.clear();
        }
    }

    // One notification as the shell keeps it. Its fields are copies, not
    // bindings: the server deletes the Notification when it closes, and
    // a card still fading out must keep its text.
    component Entry: QtObject {
        id: e

        required property Notification n
        // Never reused, unlike the server's ids: the center keys its rows
        // by it.
        required property int uid
        property date time: new Date()
        property bool popup: false
        // A pointer over its popup holds the timer.
        property bool held: false

        property string appName
        property string appIcon
        property string summary
        property string body
        property string image
        property int urgency
        property real expireTimeout
        property bool resident
        // `transient` is a reserved word in QML.
        property bool isTransient
        property var hints: ({})
        // [{ id, text }], without "default", which is the card's click.
        property var actions: []
        property bool hasDefault: false
        property string otp: ""
        // A progress bar, 0–100, from the `value` hint; -1 for none.
        property int progress: -1

        readonly property bool critical: urgency === NotificationUrgency.Critical || notifs.forcedCritical(e)
        readonly property string group: notifs.groupKey(e)
        // The buttons: the sender's actions, then Copy for a one-time
        // code.
        readonly property var buttons: actions.concat(otp !== "" ? [
                {
                    id: "otp",
                    text: `Copy ${otp}`
                }
            ] : [])

        function sync() {
            appName = n.appName;
            appIcon = n.appIcon;
            summary = n.summary;
            body = n.body;
            image = n.image;
            urgency = n.urgency;
            expireTimeout = n.expireTimeout;
            resident = n.resident;
            isTransient = n.transient;
            hints = n.hints;
            actions = n.actions.filter(a => a.identifier !== "default").map(a => ({
                        id: a.identifier,
                        text: a.text
                    }));
            hasDefault = n.actions.some(a => a.identifier === "default");
            otp = notifs.otp(summary, body);
            progress = typeof hints.value === "number" ? Math.max(0, Math.min(100, hints.value)) : -1;
        }

        // A replacement (same id, new content) is news again.
        function renew() {
            sync();
            time = new Date();
            notifs.keepTimes();
            if (!notifs.dnd && !notifs.centerOpen) {
                popup = true;
                timer.restart();
            }
        }

        // A progress notification's new body says how far it has got, as
        // its value hint does, so it refreshes without popping up (#122).
        function renewBody() {
            if (typeof n.hints.value === "number")
                sync();
            else
                renew();
        }

        // The cards drawing it (NotifCard). Once dropped, it goes with
        // the last of them.
        property int cards: 0
        property bool dropped: false

        function release() {
            if (dropped && cards <= 0)
                destroy();
        }

        onCardsChanged: release()
        onDroppedChanged: release()

        Component.onCompleted: sync()

        readonly property Timer timer: Timer {
            interval: notifs.timeout(e)
            running: e.popup && !e.held && interval > 0
            onTriggered: {
                e.popup = false;
                // Transient ones are not kept once seen.
                if (e.isTransient)
                    e.n?.expire();
            }
        }

        readonly property Connections watch: Connections {
            target: e.n

            function onClosed() {
                notifs.drop(e);
            }

            function onSummaryChanged() {
                Qt.callLater(e.renew);
            }

            function onBodyChanged() {
                Qt.callLater(e.renewBody);
            }

            // A progress tick or new buttons: refresh, without popping up.
            function onHintsChanged() {
                Qt.callLater(e.sync);
            }

            function onActionsChanged() {
                Qt.callLater(e.sync);
            }
        }
    }

    Component {
        id: entry

        Entry {}
    }
}
