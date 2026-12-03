// What happened while the session was locked: how long it has been, and,
// only where there is something to say, the battery's change, the new
// notifications (counted by the bar, never read) and the wrong PIN tries.
// `line` and `warning` are for the lock screen; `report` repeats them as a
// notification once unlocked, since face unlock can close the lock before
// they are read.
import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    id: away

    // The compositor holds the lock: the absence starts.
    property bool locked: false
    property date now: new Date()
    // The battery's charge in percent, -1 until it is known.
    property int percent: -1
    property int wrongTries: 0
    property date lastWrong

    // Shorter absences say nothing, unless a PIN was wrong.
    readonly property int quietMinutes: 5
    // In ms since the epoch, 0 before the lock took hold.
    property real since: 0
    property int startPercent: -1
    property int fresh: 0

    readonly property int minutes: since > 0 ? Math.max(0, Math.floor((now.getTime() - since) / 60000)) : 0
    readonly property bool worthSaying: since > 0 && (minutes >= quietMinutes || wrongTries > 0)
    readonly property string line: {
        if (!worthSaying)
            return "";
        const parts = ["Away " + (minutes < 60 ? minutes + " min" : Math.floor(minutes / 60) + " h " + minutes % 60 + " min")];
        const change = startPercent < 0 || percent < 0 ? 0 : percent - startPercent;
        if (change !== 0)
            parts.push("battery " + (change > 0 ? "+" : "−") + Math.abs(change) + "%");
        if (fresh > 0)
            parts.push(fresh + (fresh === 1 ? " new notification" : " new notifications"));
        return parts.join(" · ");
    }
    readonly property string warning: wrongTries > 0 ? wrongTries + (wrongTries === 1 ? " wrong PIN try" : " wrong PIN tries") + ", last at " + Qt.formatTime(lastWrong, "HH:mm") : ""

    function report() {
        if (worthSaying && (fresh > 0 || wrongTries > 0))
            Quickshell.execDetached(["notify-send", "--app-name=Lock screen", "While you were away", warning !== "" ? line + "\n" + warning : line]);
    }

    function startBattery() {
        if (since > 0 && startPercent < 0)
            startPercent = percent;
    }

    onLockedChanged: if (locked && since === 0) {
        since = Date.now();
        startBattery();
    }
    onPercentChanged: startBattery()

    Process {
        id: counter
        command: ["qs", "-c", "bar", "ipc", "call", "notifs", "countSince", String(away.since)]

        stdout: StdioCollector {
            onStreamFinished: away.fresh = parseInt(text) || 0
        }
    }

    Timer {
        interval: 5000
        running: away.since > 0
        repeat: true
        triggeredOnStart: true
        onTriggered: counter.running = true
    }
}
