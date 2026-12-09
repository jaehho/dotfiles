pragma ComponentBehavior: Bound

// What the notification center shows (#90): a header with Do Not
// Disturb and Clear all, then every notification not yet dismissed,
// newest first; an empty sheet says so. NotifCenter places it on a
// screen; it is an Item of its own so a harness can draw it.
//
// Notifications of one group (Notifs.groupKey) fold into their newest
// card while there are two or more, and the group sits where its newest
// would. Unfolded, its cards follow one another under a head with its
// name; each open of the center starts with every group folded.
//
// The keyboard is native, not a Hyprland submap: `keyHelp` lists the
// keys, and `?` shows that list in place of the cards (KeyTable.qml).
// Super alone says `superPressed`: any Super chord closes the
// center before Hyprland acts on it. It takes keys while it has focus.
//
// Its implicitHeight is what it would like; given less, the list
// scrolls.
import QtQuick
import QtQuick.Layouts
import Quickshell

Sheet {
    id: sheet

    property bool open: false
    // gg needs two presses inside a second, as in vim.
    property real gAt: 0
    // `y` copied the selected notification a moment ago.
    property bool copied: false
    // The unfolded groups, by key, as {key: true}.
    property var unfolded: ({})

    // The list's rows: a card each, {key, entry, group: {key, entries},
    // stack, head, joined}. A group of one, or a folded group, is one
    // row, its newest card with `stack` more under it; an unfolded group
    // is a row per card, `head` on the first and `joined` on all but the
    // last.
    readonly property var rows: {
        const groups = [];
        const byKey = {};
        for (const e of Notifs.list) {
            const known = e.group !== "" ? byKey[e.group] : undefined;
            if (known) {
                known.entries.push(e);
                continue;
            }
            const group = {
                key: e.group,
                entries: [e]
            };
            groups.push(group);
            if (e.group !== "")
                byKey[e.group] = group;
        }
        const rows = [];
        for (const group of groups) {
            const many = group.entries.length > 1;
            const shown = many && !sheet.unfolded[group.key] ? group.entries.slice(0, 1) : group.entries;
            shown.forEach((e, i) => rows.push({
                    key: `n${e.uid}`,
                    entry: e,
                    group: group,
                    stack: group.entries.length - shown.length,
                    head: many && shown.length > 1 && i === 0,
                    joined: i < shown.length - 1
                }));
        }
        return rows;
    }

    // The selection, as its row's key, so it stays on its card while
    // rows come and go above it. `selectedEntry`, `selectedGroup` and
    // `lastIndex` say where it was, for when its row goes.
    property string selectedKey: ""
    property var selectedEntry: null
    property string selectedGroup: ""
    property int lastIndex: 0
    readonly property int current: rows.findIndex(r => r.key === sheet.selectedKey)
    readonly property var selectedRow: current >= 0 ? rows[current] : null

    // What Keys.onPressed does, for the `?` view; keep the two in step.
    readonly property var keyHelp: [
        {
            keys: [["J"], ["↓"], ["Ctrl", "N"]],
            label: "Select the next"
        },
        {
            keys: [["K"], ["↑"], ["Ctrl", "P"]],
            label: "Select the previous"
        },
        {
            keys: [["L"], ["→"]],
            label: "Unfold its group"
        },
        {
            keys: [["H"], ["←"]],
            label: "Fold its group"
        },
        {
            keys: [["G", "G"], ["Home"]],
            label: "Select the first"
        },
        {
            keys: [["Shift", "G"], ["End"]],
            label: "Select the last"
        },
        {
            keys: [["Enter"]],
            label: "Open it and close"
        },
        {
            keys: [["Y"]],
            label: "Copy its text"
        },
        {
            keys: [["X"], ["D"], ["Delete"]],
            label: "Dismiss it"
        },
        {
            keys: [["Shift", "X"]],
            label: "Dismiss its group"
        },
        {
            keys: [["Shift", "C"]],
            label: "Clear all"
        },
        {
            keys: [[","], ["<"]],
            label: "Press its first button"
        },
        {
            keys: [["."], [">"]],
            label: "Press its second button"
        },
        {
            keys: [["3–9"]],
            label: "Press its third to ninth"
        },
        {
            keys: [["Q"], ["Esc"]],
            label: "Back out, or close"
        }
    ]

    signal closeRequested
    signal superPressed

    implicitHeight: column.implicitHeight + Theme.space.md * 2

    onOpenChanged: {
        if (open) {
            keyTable.shown = false;
            unfolded = {};
            select(0);
        }
    }

    // The selected row went. Its card folded into its group: the
    // group's row takes the selection. It was dismissed: the row now in
    // its place does, kept inside its group while the group lasts, so x
    // goes down a folded group card by card.
    onRowsChanged: {
        const index = rows.findIndex(r => r.key === selectedKey);
        if (index >= 0) {
            lastIndex = index;
            return;
        }
        if (selectedKey === "")
            return;
        const folded = rows.findIndex(r => r.group.entries.includes(selectedEntry));
        if (folded >= 0) {
            select(folded);
            return;
        }
        const first = selectedGroup === "" ? -1 : rows.findIndex(r => r.group.key === selectedGroup);
        if (first < 0) {
            select(lastIndex);
            return;
        }
        let last = first;
        while (last + 1 < rows.length && rows[last + 1].group.key === selectedGroup)
            last++;
        select(Math.max(first, Math.min(last, lastIndex)));
    }

    onCurrentChanged: {
        if (current >= 0)
            list.positionViewAtIndex(current, ListView.Contain);
    }

    // Select a row by its place, kept inside the list.
    function select(index) {
        if (rows.length === 0) {
            selectedKey = "";
            selectedEntry = null;
            selectedGroup = "";
            return;
        }
        const r = rows[Math.max(0, Math.min(rows.length - 1, index))];
        selectedKey = r.key;
        selectedEntry = r.entry;
        selectedGroup = r.group.key;
        lastIndex = rows.indexOf(r);
    }

    // Fold or unfold a group. A selected card that folds away hands the
    // selection to its group's row (onRowsChanged).
    function setFolded(group, fold) {
        if (!group || group.entries.length < 2)
            return;
        const next = Object.assign({}, unfolded);
        if (fold)
            delete next[group.key];
        else
            next[group.key] = true;
        unfolded = next;
    }

    // Activate a button of the selected notification by its place.
    function press(index) {
        if (!selectedRow || index >= selectedRow.entry.buttons.length)
            return;
        Notifs.activate(selectedRow.entry, selectedRow.entry.buttons[index].id);
    }

    function copy() {
        if (!selectedRow)
            return;
        Notifs.copy(selectedRow.entry);
        sheet.copied = true;
        copiedFor.restart();
    }

    // Dismiss every card of a group. The selection, if it was in the
    // group, then takes the row in the group's place, not the place the
    // group's last card reached as the cards above it went.
    function dismissGroup(group) {
        const index = selectedRow?.group === group ? current : -1;
        for (const e of group.entries.slice())
            Notifs.dismiss(e);
        if (index >= 0)
            select(index);
    }

    Timer {
        id: copiedFor
        interval: 2000
        onTriggered: sheet.copied = false
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Super_L || event.key === Qt.Key_Super_R || event.key === Qt.Key_Meta) {
            sheet.superPressed();
            return;
        }
        const ctrl = event.modifiers & Qt.ControlModifier;
        const shift = event.modifiers & Qt.ShiftModifier;
        const key = event.key;
        if (keyTable.take(event, false))
            return;
        if (key === Qt.Key_Down || key === Qt.Key_J || (ctrl && key === Qt.Key_N))
            sheet.select(current + 1);
        else if (key === Qt.Key_Up || key === Qt.Key_K || (ctrl && key === Qt.Key_P))
            sheet.select(current - 1);
        else if (key === Qt.Key_Right || key === Qt.Key_L)
            sheet.setFolded(selectedRow?.group, false);
        else if (key === Qt.Key_Left || key === Qt.Key_H)
            sheet.setFolded(selectedRow?.group, true);
        else if (key === Qt.Key_Home)
            sheet.select(0);
        else if (key === Qt.Key_End || (key === Qt.Key_G && shift))
            sheet.select(rows.length - 1);
        else if (key === Qt.Key_G) {
            if (Date.now() - gAt < 1000) {
                sheet.select(0);
                gAt = 0;
            } else
                gAt = Date.now();
        } else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
            if (selectedRow)
                Notifs.activate(selectedRow.entry, "default");
            sheet.closeRequested();
        } else if (key === Qt.Key_C && shift) {
            Notifs.clear();
        } else if (key === Qt.Key_Y) {
            sheet.copy();
        } else if (key === Qt.Key_X && shift) {
            if (selectedRow)
                sheet.dismissGroup(selectedRow.group);
        } else if (key === Qt.Key_X || key === Qt.Key_D || key === Qt.Key_Delete) {
            if (selectedRow)
                Notifs.dismiss(selectedRow.entry);
        } else if (key === Qt.Key_Less || key === Qt.Key_Comma)
            sheet.press(0);
        else if (key === Qt.Key_Greater || key === Qt.Key_Period)
            sheet.press(1);
        else if (key >= Qt.Key_3 && key <= Qt.Key_9)
            sheet.press(key - Qt.Key_1);
        else if (key === Qt.Key_Q || key === Qt.Key_Escape)
            sheet.closeRequested();
        else
            return;
        event.accepted = true;
    }

    ColumnLayout {
        id: column

        anchors.fill: parent
        anchors.margins: Theme.space.md
        spacing: Theme.space.sm

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space.sm

            Line {
                Layout.leftMargin: Theme.space.xs
                text: "Notifications"
                size: Theme.font.title
                weight: Font.DemiBold
                color: Theme.colors.fg
            }

            // The count, as a small pill.
            Rectangle {
                visible: Notifs.count > 0
                implicitHeight: 20
                implicitWidth: Math.max(implicitHeight, countText.implicitWidth + Theme.space.sm * 2)
                radius: Theme.radius.pill
                color: Theme.colors.bg1

                Line {
                    id: countText
                    anchors.centerIn: parent
                    text: Notifs.count
                    size: Theme.font.small
                    weight: Font.Medium
                    color: Theme.colors.fg
                }
            }

            // What `y` did, in the room the header has spare.
            Line {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                text: "Copied"
                size: Theme.font.small
                color: Theme.colors.green
                opacity: sheet.copied ? 1 : 0

                Behavior on opacity {
                    Anim {
                        speed: "fast"
                    }
                }
            }

            IconButton {
                icon: Notifs.dnd ? "notifications_off" : "notifications_active"
                active: Notifs.dnd
                activeTint: Theme.colors.red
                onClicked: Notifs.dnd = !Notifs.dnd
            }

            PillButton {
                text: "Clear all"
                icon: "clear_all"
                tint: Theme.colors.grey2
                enabled: Notifs.count > 0
                onClicked: Notifs.clear()
            }
        }

        // Under Do Not Disturb, a reminder that nothing pops up.
        Line {
            Layout.fillWidth: true
            Layout.leftMargin: Theme.space.xs
            visible: Notifs.dnd
            text: "Do Not Disturb is on: nothing pops up."
            size: Theme.font.smaller
            color: Theme.colors.red
        }

        ListView {
            id: list

            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: contentHeight
            visible: Notifs.count > 0 && !keyTable.shown
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            highlightFollowsCurrentItem: false
            keyNavigationEnabled: false
            currentIndex: -1

            model: ScriptModel {
                values: sheet.rows
                objectProp: "key"
            }

            // The cards of an unfolded group sit closer together than
            // the groups do, so the group reads as one.
            delegate: NotifCard {
                required property var modelData
                required property int index

                width: list.width
                gap: index === list.count - 1 ? 0 : modelData?.joined ? Theme.space.xs : Theme.space.sm
                entry: modelData.entry
                stack: modelData?.stack ?? 0
                heads: modelData?.head ? modelData.group.entries.length : 0
                selected: sheet.open && modelData?.key === sheet.selectedKey
                keys: selected
                onUnfold: sheet.setFolded(modelData.group, false)
                onFold: sheet.setFolded(modelData.group, true)
                onClearGroup: sheet.dismissGroup(modelData.group)
            }

            add: Transition {
                Anim {
                    property: "opacity"
                    from: 0
                    to: 1
                    curve: "enter"
                }
            }

            remove: Transition {
                Anim {
                    property: "opacity"
                    to: 0
                    speed: "fast"
                    curve: "exit"
                }
            }

            displaced: Transition {
                Anim {
                    property: "y"
                }
                Anim {
                    property: "opacity"
                    to: 1
                }
            }
        }

        KeyTable {
            id: keyTable

            Layout.fillWidth: true
            Layout.leftMargin: Theme.space.xs
            Layout.topMargin: Theme.space.xs
            Layout.bottomMargin: Theme.space.xs
            rows: sheet.keyHelp
        }

        // Nothing left: a bell and a line, centered in the sheet's width.
        Item {
            Layout.fillWidth: true
            Layout.topMargin: Theme.space.xl
            Layout.bottomMargin: Theme.space.xl
            visible: Notifs.count === 0 && !keyTable.shown
            implicitHeight: empty.implicitHeight

            Column {
                id: empty

                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.space.sm

                Icon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    name: "notifications"
                    size: 40
                    weight: 300
                    color: Theme.colors.grey0
                }

                Line {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "No notifications"
                    size: Theme.font.body
                    color: Theme.colors.grey2
                }
            }
        }
    }
}
