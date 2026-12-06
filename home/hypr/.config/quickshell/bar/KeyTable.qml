pragma ComponentBehavior: Bound

// A sheet's own keys, shown on `?` in place of its content: each row's
// keys against the gutter as keycaps, a chord's caps side by side and
// its alternatives split by a slash, and what they do against the
// spine, as the keybind sheet's list does (DESIGN.md, Key table). The
// sheet's key handler calls `take` first and hides its content while
// `shown`.
import QtQuick
import QtQuick.Layouts

GridLayout {
    id: table

    // [{keys: [["J"], ["Ctrl", "N"]], label: "Select the next"}]: each
    // inner list is one chord, and the chords are alternatives. The `?`
    // row is added after them.
    property var rows: []
    property bool shown: false
    // The sheet has a search field, which takes `?` as text once it
    // holds some (`take`'s `typing`).
    property bool field: false
    readonly property var allRows: rows.concat([
        {
            keys: [["?"]],
            label: table.field ? "Show or hide these keys (field empty)" : "Show or hide these keys"
        }
    ])

    // `?` shows or hides the table, and while it shows it takes every
    // key, q and Esc hiding it again, since what the sheet's keys act on
    // is out of sight. A sheet whose field holds text (`typing`) gets
    // its `?` typed instead.
    function take(event, typing) {
        if (event.key === Qt.Key_Question && (table.shown || !typing))
            table.shown = !table.shown;
        else if (!table.shown)
            return false;
        else if (event.key === Qt.Key_Q || event.key === Qt.Key_Escape)
            table.shown = false;
        event.accepted = true;
        return true;
    }

    visible: shown
    columns: 2
    columnSpacing: Theme.space.md
    rowSpacing: Theme.space.xs

    Repeater {
        model: table.allRows

        Row {
            id: chords

            required property var modelData
            required property int index

            Layout.row: index
            Layout.column: 0
            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
            spacing: Theme.space.xs

            Repeater {
                model: chords.modelData.keys

                Row {
                    id: chord

                    required property var modelData
                    required property int index

                    spacing: Theme.space.xs

                    Line {
                        visible: chord.index > 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: "/"
                        mono: true
                        size: Theme.font.small
                        color: Theme.colors.grey2
                    }

                    Row {
                        spacing: 3

                        Repeater {
                            model: chord.modelData

                            Keycap {
                                required property string modelData

                                text: modelData
                            }
                        }
                    }
                }
            }
        }
    }

    Repeater {
        model: table.allRows

        Line {
            required property var modelData
            required property int index

            Layout.row: index
            Layout.column: 1
            Layout.fillWidth: true
            elide: Text.ElideRight
            text: modelData.label
            color: Theme.colors.grey2
        }
    }
}
