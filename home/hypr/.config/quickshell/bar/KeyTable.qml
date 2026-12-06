pragma ComponentBehavior: Bound

// A sheet's own keys, as its `?` view draws them: each row's keys against
// the gutter as keycaps, a chord's caps side by side and its alternatives
// split by a slash, and what they do against the spine, as the keybind
// sheet's list does (DESIGN.md, Keycaps).
import QtQuick
import QtQuick.Layouts

GridLayout {
    id: table

    // [{keys: [["J"], ["Ctrl", "N"]], label: "Select the next"}]: each
    // inner list is one chord, and the chords are alternatives.
    property var rows: []

    columns: 2
    columnSpacing: Theme.space.md
    rowSpacing: Theme.space.xs

    Repeater {
        model: table.rows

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
        model: table.rows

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
