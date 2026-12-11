// Things that want attention, as waybar's group/status: the tray behind
// its chevron, who is using the screen or the mic, stay-awake, what
// keeps the laptop from suspending, notifications, dash's alerts, a
// pending reboot and failed units. All but the chevron, stay-awake and
// the bell hide while they have nothing to say.
//
// The tray is a grid grown out of the right island (TrayGrid.qml),
// opened from the chevron by resting the pointer on it, a click or
// Super+'. An app asking for attention comes out beside the chevron by
// itself, on an orange pill, until the grid is opened; every other
// tray icon rests grey (TraySlot.qml). Icons are Material Symbols (#89),
// filled while they report something on.
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import Quickshell.Services.SystemTray
import Quickshell.Services.UPower
import Quickshell.Widgets

Row {
    id: attention

    required property var bar
    readonly property var colors: bar.colors
    readonly property alias chevron: chevron
    readonly property string bin: Quickshell.env("HOME") + "/.local/bin/"
    // Passive items (udiskie with nothing mounted) stay hidden, as in
    // waybar.
    readonly property var trayItems: SystemTray.items.values.filter(item => item.status !== Status.Passive).sort((a, b) => bar.trayName(a).localeCompare(bar.trayName(b)))
    readonly property var calling: trayItems.filter(item => item.status === Status.NeedsAttention)

    // Refreshed by hypr-idle-toggle over IPC, and every 30 seconds.
    function probeAwake() {
        awakeProbe.running = true;
        awakeRecheck.restart();
    }

    function probeSleepless() {
        sleeplessProbe.running = true;
    }

    function run(command) {
        Quickshell.execDetached(command);
    }

    // An app asking for attention comes out beside the chevron by
    // itself, until the grid is opened (it is in the grid too).
    Item {
        id: callers
        width: !attention.bar.trayOpen && attention.calling.length > 0 ? callRow.implicitWidth : 0
        height: 24
        clip: true

        Behavior on width {
            NumberAnimation {
                duration: 250
                easing.type: Easing.OutCubic
            }
        }

        Row {
            id: callRow
            anchors.right: parent.right
            leftPadding: 3
            rightPadding: 3
            spacing: 6

            Repeater {
                model: attention.calling

                TraySlot {
                    required property var modelData

                    bar: attention.bar
                    item: modelData
                }
            }
        }
    }

    // Opens the grid; the grid hangs from it.
    BarButton {
        id: chevron

        bar: attention.bar
        icon: attention.bar.trayOpen ? "expand_less" : "expand_more"
        tip: attention.bar.trayOpen ? "Hide the tray" : "Tray (Super+')"
        onClicked: attention.bar.toggleTray()

        // Resting on it opens the grid; passing over does not.
        Timer {
            interval: attention.bar.hoverDelay
            running: chevron.hovered && !attention.bar.trayOpen
            onTriggered: attention.bar.hoverTray()
        }
    }

    // Which app has the screen or the mic: red for the screen, which can
    // show what was not meant to be shown, orange for the mic. A stream
    // counts while its link runs (waybar: node state running); peak
    // meters on a monitor port do not count.
    Item {
        id: privacy

        readonly property var using: {
            const found = {
                screen: [],
                mic: []
            };
            for (const group of Pipewire.linkGroups.values) {
                const node = group.target;
                if (group.state !== PwLinkState.Active || !node)
                    continue;
                const props = node.properties;
                const kind = props["media.class"] ?? "";
                const name = props["application.name"] || node.description || node.name;
                if (kind.startsWith("Stream/Input/Video"))
                    found.screen.push(name);
                else if (kind.startsWith("Stream/Input/Audio") && props["stream.monitor"] !== "true")
                    found.mic.push(name);
            }
            return {
                screen: [...new Set(found.screen)],
                mic: [...new Set(found.mic)]
            };
        }

        visible: using.screen.length + using.mic.length > 0
        width: visible ? marks.width : 0
        height: 24

        PwObjectTracker {
            objects: [...Pipewire.linkGroups.values, ...Pipewire.nodes.values.filter(n => n.isStream || n.type === PwNodeType.Untracked)]
        }

        Row {
            id: marks

            BarButton {
                visible: privacy.using.screen.length > 0
                bar: attention.bar
                interactive: false
                icon: "screen_share"
                fill: 1
                tint: attention.colors.red
                tip: `Sharing the screen: ${privacy.using.screen.join(", ")}`
            }

            BarButton {
                visible: privacy.using.mic.length > 0
                bar: attention.bar
                interactive: false
                icon: "mic"
                fill: 1
                tint: attention.colors.orange
                tip: `Using the mic: ${privacy.using.mic.join(", ")}`
            }
        }
    }

    // Stay awake blocks suspend only: a hypr-lid-inhibit lid inhibitor
    // (hypr-idle-toggle), which hypr-suspend-ok also reads.
    // hypridle must run in both states, since it alone answers logind's
    // Lock: without it every Lock does nothing, which shows in red, and a
    // click then only starts hypridle, leaving stay awake as it was.
    BarButton {
        id: awake

        property bool idleOff: false
        property bool lidHeld: false
        readonly property bool on: lidHeld

        bar: attention.bar
        icon: "coffee"
        fill: on ? 1 : 0
        tint: idleOff ? attention.colors.red : on ? attention.colors.orange : attention.colors.grey2
        tip: idleOff ? `hypridle is not running, so Lock does nothing. Click to start it${on ? "; stay awake stays on" : ""}` : on ? "Stay awake: ON (no suspend; the screen still dims and turns off)" : "Stay awake: OFF"
        onClicked: attention.run([attention.bin + "hypr-settings-menu", "awake"])

        // hypridle's pgrep status, then how many of our inhibitors logind
        // lists.
        Process {
            id: awakeProbe
            command: ["sh", "-c", "pgrep -x hypridle >/dev/null; echo $? $(systemd-inhibit --list --no-legend --no-pager | awk '$1 == \"hypr-lid-inhibit\"' | wc -l)"]
            stdout: StdioCollector {
                onStreamFinished: {
                    const [idle, lid] = text.trim().split(" ").map(Number);
                    awake.idleOff = idle !== 0;
                    awake.lidHeld = lid > 0;
                }
            }
        }

        Timer {
            running: true
            triggeredOnStart: true
            interval: 30000
            repeat: true
            onTriggered: attention.probeAwake()
        }

        // A toggle's inhibitor and hypridle land a moment after its
        // refresh call.
        Timer {
            id: awakeRecheck
            interval: 1500
            onTriggered: {
                awakeProbe.running = true;
                attention.probeSleepless();
            }
        }
    }

    // Shown only while closing the lid or leaving it idle would not
    // suspend the laptop; the tip names each reason and what it stops
    // (hypr-sleep-blockers). A click shows the tip at once, for touch.
    BarButton {
        id: sleepless

        property var reasons: []

        readonly property var stops: ({
                paused: "idle paused, screen stays on",
                refused: "idle suspend refused",
                deferred: "idle suspend deferred"
            })

        visible: reasons.length > 0
        bar: attention.bar
        icon: "bedtime_off"
        fill: 1
        tint: attention.colors.orange
        tip: ["Won't suspend"].concat(reasons.map(r => `${r.who}: ${[r.lid ? "lid close" : "", sleepless.stops[r.idle] ?? ""].filter(s => s !== "").join(", ")}`)).join("\n")
        onClicked: attention.bar.tipFor = sleepless

        Process {
            id: sleeplessProbe
            command: [attention.bin + "hypr-sleep-blockers", "--json"]
            stdout: StdioCollector {
                onStreamFinished: {
                    try {
                        sleepless.reasons = JSON.parse(text);
                    } catch (error) {}
                }
            }
        }

        Timer {
            running: true
            triggeredOnStart: true
            interval: 15000
            repeat: true
            onTriggered: attention.probeSleepless()
        }

        // The charger and a monitor are reasons too; look again as soon
        // as either comes or goes.
        Connections {
            target: UPower
            function onOnBatteryChanged() {
                attention.probeSleepless();
            }
        }

        Connections {
            target: Quickshell
            function onScreensChanged() {
                attention.probeSleepless();
            }
        }
    }

    // The notification count (Notifs.qml), orange while something waits;
    // red under Do Not Disturb, which silences everything and must not be
    // forgotten. A click opens the center on this bar's screen.
    BarButton {
        id: bell

        readonly property bool quiet: Notifs.dnd
        readonly property bool waiting: !quiet && Notifs.count > 0

        bar: attention.bar
        icon: quiet ? "notifications_off" : "notifications"
        fill: waiting ? 1 : 0
        text: waiting ? String(Notifs.count) : ""
        tint: quiet ? attention.colors.red : waiting ? attention.colors.orange : attention.colors.grey2
        tip: quiet ? "Do Not Disturb is on" : Notifs.count === 0 ? "No notifications" : Notifs.count === 1 ? "1 notification" : `${Notifs.count} notifications`
        onClicked: Notifs.toggleRequested(attention.bar.screen.name)
        onRightClicked: attention.run([attention.bin + "hypr-settings-menu", "dnd"])
    }

    // dash's red-only glance (jaehho/dash#29): empty at rest, red when a
    // session waits, a unit failed, a quota ran out or a backup is stale.
    BarButton {
        id: dash

        property var state: ({})

        visible: (state.text ?? "") !== ""
        bar: attention.bar
        text: state.text ?? ""
        tint: [].concat(state.class ?? []).includes("alert") ? attention.colors.red : attention.colors.grey2
        hoverTint: tint
        tip: state.tooltip ?? ""
        onClicked: attention.run([attention.bin + "dash-data", "alerts-click"])

        Process {
            id: dashProbe
            command: [attention.bin + "dash-data", "alerts"]
            stdout: StdioCollector {
                onStreamFinished: {
                    try {
                        dash.state = JSON.parse(text);
                    } catch (error) {}
                }
            }
        }

        Timer {
            running: true
            triggeredOnStart: true
            interval: 30000
            repeat: true
            onTriggered: dashProbe.running = true
        }
    }

    // The running kernel's modules are gone, so a driver that is not yet
    // loaded cannot load until a reboot. Asking is the confirmation: a
    // click opens a one-row menu.
    BarButton {
        id: reboot

        property string kernel: ""
        property string installed: ""

        visible: kernel !== ""
        bar: attention.bar
        bold: true
        icon: "restart_alt"
        text: "Reboot"
        tint: attention.colors.red
        hoverTint: tint
        wash: attention.colors.red
        tip: `Kernel upgrade pending reboot\nrunning: ${kernel}\ninstalled: ${installed}`
        onClicked: attention.bar.toggleMenu(reboot, [
            {
                text: "Reboot now",
                run: () => attention.run(["sh", "-c", `sleep 0.2; exec "${attention.bin}hypr-settings-menu" reboot`])
            }
        ])

        Process {
            id: kernelProbe
            command: ["sh", "-c", 'r=$(uname -r); [ -d "/lib/modules/$r" ] || printf "%s\\n%s\\n" "$r" "$(ls -1 /lib/modules | paste -sd, -)"']
            stdout: StdioCollector {
                onStreamFinished: {
                    const [kernel, installed] = text.split("\n");
                    reboot.kernel = kernel ?? "";
                    reboot.installed = installed ?? "";
                }
            }
        }

        Timer {
            running: true
            triggeredOnStart: true
            interval: 300000
            repeat: true
            onTriggered: kernelProbe.running = true
        }
    }

    // Failed units, system and user alike; a click shows them in a tmux
    // pane (hypr-failed-units).
    BarButton {
        id: failed

        property int system: 0
        property int user: 0

        visible: system + user > 0
        bar: attention.bar
        icon: "error"
        fill: 1
        text: String(system + user)
        tint: attention.colors.red
        tip: `Failed units: ${system} system, ${user} user`
        onClicked: attention.run([attention.bin + "hypr-failed-units"])

        Process {
            id: failedProbe
            command: ["sh", "-c", "systemctl show -P NFailedUnits; systemctl --user show -P NFailedUnits"]
            stdout: StdioCollector {
                onStreamFinished: {
                    const [system, user] = text.trim().split("\n").map(Number);
                    failed.system = system || 0;
                    failed.user = user || 0;
                }
            }
        }

        Timer {
            running: true
            triggeredOnStart: true
            interval: 15000
            repeat: true
            onTriggered: failedProbe.running = true
        }
    }
}
