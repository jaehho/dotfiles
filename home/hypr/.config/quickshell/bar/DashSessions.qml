// The SESSIONS card: the live Claude Code sessions, one row each,
// waiting ones first (they need you); all of them, unless the other
// cards leave too little room, and then the rest fold into "…and N
// more". Waiting is red, with what it waits for in place of the
// project, and its clock turns red too after 10 min, so a stuck session
// is not mistaken for one that only just asked. A row focuses its kitty
// and tmux pane (dash-focus-session); the card opens tmux's session
// tree.
//
// On the shell base (#89): a status dot, the session's name and project
// in Mono (identifiers), its status in words, how long in Mono.
import QtQuick
import QtQuick.Layouts
import Quickshell

DashCard {
    id: card

    required property var feed

    // The height the other cards leave this one (DashSheet). The panel
    // never scrolls (.claude/rules/dash-panel.md), so the rows that don't
    // fit in it fold into the "…and N more" line.
    property real room: Infinity
    readonly property int cap: {
        const space = card.room - card.frame;
        const step = probe.implicitHeight + list.spacing;
        if (card.items.length * step - list.spacing <= space)
            return card.items.length;
        return Math.max(0, Math.floor((space - moreLine.Layout.topMargin - moreLine.implicitHeight) / step));
    }
    readonly property var sess: feed.board ? feed.board.sessions : null
    readonly property var items: {
        const all = sess && sess.items ? sess.items : [];
        return all.filter(i => i.status === "waiting").concat(all.filter(i => i.status !== "waiting"));
    }
    readonly property var rest: items.slice(cap)
    readonly property int restWaiting: rest.filter(i => i.status === "waiting").length

    function tint(status) {
        return status === "waiting" ? Theme.colors.red : Theme.colors.grey2;
    }

    // "…and 8 more · 7 busy · 1 idle"
    function more() {
        if (!card.rest.length)
            return "";
        const by = {};
        for (const i of card.rest)
            by[i.status] = (by[i.status] || 0) + 1;
        const bits = ["waiting", "busy", "idle"].filter(k => by[k]).map(k => by[k] + " " + k);
        return "…and " + card.rest.length + " more" + (bits.length ? " · " + bits.join(" · ") : "");
    }

    title: "Sessions"
    icon: "terminal"
    detail: sess && sess.total ? String(sess.total) : ""
    cmd: ["kitty", "-e", "tmux", "choose-tree", "-Zs"]
    dimmed: feed.boardDown

    ColumnLayout {
        id: list
        Layout.fillWidth: true
        spacing: 2

        // A row's height for `cap`; hidden, it takes no room.
        DashRow {
            id: probe
            visible: false
        }

        Repeater {
            model: card.items.slice(0, card.cap)

            delegate: DashRow {
                id: sessionRow

                required property var modelData
                readonly property bool waiting: modelData.status === "waiting"
                readonly property bool stuck: waiting && !!modelData.statusAt && card.feed.since(modelData.statusAt) > 600
                // The project, unless the name already starts with it; a
                // lane only when it is not the default (native).
                readonly property string meta: [modelData.project && !(modelData.name || "").startsWith(modelData.project) ? modelData.project : "", modelData.lane !== "native" ? modelData.lane : ""].filter(x => x).join(" · ")

                interactive: true
                onClicked: card.launch("", [Quickshell.env("HOME") + "/.local/bin/dash-focus-session", "" + modelData.pid])

                RowLayout {
                    anchors.fill: parent
                    spacing: Theme.space.sm

                    Rectangle {
                        Layout.preferredWidth: 8
                        Layout.preferredHeight: 8
                        radius: Theme.radius.pill
                        color: card.tint(sessionRow.modelData.status)
                    }

                    Line {
                        text: sessionRow.modelData.name
                        mono: true
                        color: Theme.colors.fg
                        elide: Text.ElideRight
                        Layout.maximumWidth: 150
                    }

                    // What a waiting session waits for ("permission: Bash"),
                    // else the project or lane.
                    Line {
                        Layout.fillWidth: true
                        text: sessionRow.waiting ? (sessionRow.modelData.waitingFor || "") : sessionRow.meta
                        mono: true
                        size: Theme.font.smaller
                        color: sessionRow.waiting ? Theme.colors.red : Theme.colors.grey2
                        elide: Text.ElideRight
                    }

                    Line {
                        text: sessionRow.modelData.status
                        size: Theme.font.small
                        color: card.tint(sessionRow.modelData.status)
                    }

                    // How long in this status: busy means running, not
                    // finished.
                    Line {
                        Layout.preferredWidth: 40
                        horizontalAlignment: Text.AlignRight
                        text: card.feed.dur(card.feed.since(sessionRow.modelData.statusAt || sessionRow.modelData.startedAt))
                        mono: true
                        size: Theme.font.smaller
                        color: sessionRow.stuck ? Theme.colors.red : Theme.colors.grey2
                    }
                }
            }
        }

        Line {
            id: moreLine
            visible: text !== ""
            Layout.topMargin: Theme.space.xs
            text: card.more()
            size: Theme.font.small
            color: card.restWaiting > 0 ? Theme.colors.red : Theme.colors.grey2
        }

        Line {
            visible: card.items.length === 0
            text: card.feed.board ? "No live sessions" : "…"
            color: Theme.colors.grey2
        }
    }
}
