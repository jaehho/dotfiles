pragma ComponentBehavior: Bound

// One notification as a card (#90), the same in the popups and in the
// center: the sender's picture or icon, its name and age, the summary,
// the body and the action buttons.
//
// A click runs the default action (Notifs.activate). Dragging it
// sideways past a third of its width dismisses it. The pointer over it
// holds its popup timer, and shows the close button and, when the text
// is cut, the expand button. Critical ones carry a red edge.
//
// `popup` draws it as its own sheet, with a shadow, for the popups; in
// the center it is a card on the center's sheet. `selected` is the
// center's keyboard row, and `keys` shows the action keys on its
// buttons. `stack` is how many cards of its group are folded under it
// in the center: their edges show below it, the group's count beside
// its age, and a click asks to `unfold` the group instead of running
// the default action. `heads` is the size of the unfolded group whose
// first card it is: the group's head shows above it, with its name and
// count and buttons that ask to `fold` or `clearGroup`. `gap` is room
// left empty below it, for a list that spaces its cards unevenly.
//
// The head is drawn by the card, not by an item around it, because the
// card must be its list's delegate itself: a card nested in a delegate
// item went on drawing after its Component.onDestruction had released
// its entry, and read the destroyed entry (Notifs.drop).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets

Item {
    id: card

    required property var entry
    property bool popup: false
    property bool selected: false
    property bool keys: false
    property bool expanded: false
    property int stack: 0
    property int heads: 0
    property int gap: 0
    readonly property bool hovered: hover.hovered

    signal unfold
    signal fold
    signal clearGroup

    readonly property color accent: entry.critical ? Theme.colors.red : Theme.colors.blue
    // notify-send -i sends an image-path, which Quickshell serves as
    // image://icon/<it>: a theme icon name is the app's icon, not a
    // picture; a path (image://icon//home/...) is a picture.
    readonly property bool themedImage: /^image:\/\/icon\/[^\/]/.test(card.entry.image)
    readonly property string picture: card.themedImage ? "" : card.entry.image
    readonly property string iconSource: {
        const icon = card.entry.appIcon;
        if (icon === "")
            return card.themedImage ? card.entry.image : "";
        if (icon.startsWith("/"))
            return "file://" + icon;
        if (/^(file|image|https?):/.test(icon))
            return icon;
        return Quickshell.iconPath(icon, true);
    }
    // Keys for the action buttons, as swaync's fork labelled them.
    readonly property var actionKeys: ["<", ">", "3", "4", "5", "6", "7", "8", "9"]

    implicitHeight: content.y + content.implicitHeight + (card.stack > 0 ? edges.implicitHeight : 0) + card.gap

    // Keep the entry this card was made for: a list drops the model
    // value to null while the card is still fading out. And hold it, so
    // a dismissed entry lives until the last card drawing it has gone
    // (Notifs.drop): the center's exit animation stops while the center
    // is unmapped, so a card closed with it outlives the dismissal until
    // the next open (#90).
    Component.onCompleted: {
        card.entry = card.entry;
        card.entry.cards++;
    }

    Component.onDestruction: {
        if (card.entry)
            card.entry.cards--;
    }

    onHoveredChanged: card.entry.held = hovered

    HoverHandler {
        id: hover
    }

    RowLayout {
        id: head

        width: card.width
        visible: card.heads > 0
        spacing: Theme.space.xs

        // A long name gives way, the count never does.
        Line {
            Layout.leftMargin: Theme.space.xs
            Layout.fillWidth: true
            Layout.maximumWidth: implicitWidth
            text: card.entry.appName || "Notification"
            elide: Text.ElideRight
            size: Theme.font.small
            weight: Font.Bold
            font.capitalization: Font.AllUppercase
            color: Theme.colors.grey2
        }

        Line {
            text: card.heads
            size: Theme.font.small
            color: Theme.colors.grey2
        }

        Item {
            Layout.fillWidth: true
        }

        IconButton {
            icon: "unfold_less"
            size: Theme.icon.small
            onClicked: card.fold()
        }

        IconButton {
            icon: "clear_all"
            size: Theme.icon.small
            onClicked: card.clearGroup()
        }
    }

    Item {
        id: content

        y: head.visible ? head.height + Theme.space.xs : 0
        width: card.width
        implicitHeight: column.implicitHeight + Theme.space.md * 2

        // Back where it was after a drag that did not go far enough.
        Behavior on x {
            enabled: !drag.active
            Anim {}
        }

        DragHandler {
            id: drag
            yAxis.enabled: false
            xAxis.enabled: true
            onActiveChanged: {
                if (active)
                    return;
                if (Math.abs(content.x) > card.width / 3)
                    Notifs.dismiss(card.entry);
                else
                    content.x = 0;
            }
        }

        Sheet {
            visible: card.popup
            anchors.fill: parent
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.radius.surface
            color: card.popup ? "transparent" : Theme.surface.card
            border.width: card.entry.critical ? 1 : 0
            border.color: Theme.colors.withAlpha(Theme.colors.red, 0.5)

            StateLayer {
                selected: card.selected
                onClicked: () => card.stack > 0 ? card.unfold() : Notifs.activate(card.entry, "default")
            }
        }

        RowLayout {
            id: column

            anchors.fill: parent
            anchors.margins: Theme.space.md
            spacing: Theme.space.md

            // The sender's picture, else its icon, else a bell, in a
            // round frame; a picture wears the app icon as a badge.
            Item {
                Layout.alignment: Qt.AlignTop
                implicitWidth: 40
                implicitHeight: 40

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radius.pill
                    color: Theme.colors.withAlpha(card.accent, 0.14)
                    visible: card.picture === ""
                }

                ClippingRectangle {
                    anchors.fill: parent
                    radius: Theme.radius.pill
                    color: "transparent"
                    visible: card.picture !== ""

                    Image {
                        anchors.fill: parent
                        source: card.picture
                        fillMode: Image.PreserveAspectCrop
                        sourceSize: Qt.size(80, 80)
                        asynchronous: true
                    }
                }

                IconImage {
                    id: appIcon
                    readonly property bool badge: card.picture !== ""

                    visible: card.iconSource !== "" && status !== Image.Error
                    implicitSize: badge ? 18 : 24
                    anchors.centerIn: badge ? undefined : parent
                    anchors.right: badge ? parent.right : undefined
                    anchors.bottom: badge ? parent.bottom : undefined
                    anchors.margins: -2
                    source: card.iconSource
                    asynchronous: true
                }

                Icon {
                    visible: card.picture === "" && !appIcon.visible
                    anchors.centerIn: parent
                    name: card.entry.critical ? "priority_high" : "notifications"
                    fill: 1
                    color: card.accent
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                spacing: 2

                // "App · 5m"; a long name gives way, the age never does.
                Row {
                    id: header

                    Layout.fillWidth: true
                    // The buttons float over this row's end; keep the
                    // text out from under them.
                    Layout.rightMargin: tools.width
                    spacing: Theme.space.xs

                    Line {
                        width: Math.min(implicitWidth, header.width - age.implicitWidth - header.spacing * 2 - dot.implicitWidth - (count.visible ? count.width + header.spacing : 0))
                        elide: Text.ElideRight
                        text: card.entry.appName || "Notification"
                        size: Theme.font.small
                        color: Theme.colors.grey2
                    }

                    Line {
                        id: dot
                        text: "·"
                        size: Theme.font.small
                        color: Theme.colors.grey2
                    }

                    Line {
                        id: age
                        text: Notifs.ago(card.entry.time)
                        size: Theme.font.small
                        color: Theme.colors.grey2
                    }

                    // The folded group's count, as the center's pill.
                    Rectangle {
                        id: count
                        visible: card.stack > 0
                        anchors.verticalCenter: age.verticalCenter
                        implicitHeight: 16
                        implicitWidth: Math.max(implicitHeight, countText.implicitWidth + Theme.space.sm)
                        radius: Theme.radius.pill
                        color: Theme.colors.bg1

                        Line {
                            id: countText
                            anchors.centerIn: parent
                            text: card.stack + 1
                            size: Theme.font.small
                            weight: Font.Medium
                            color: Theme.colors.fg
                        }
                    }
                }

                Line {
                    id: summary
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: card.entry.summary
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: card.expanded ? 100 : 2
                    elide: Text.ElideRight
                    size: Theme.font.body
                    weight: Font.DemiBold
                    color: Theme.colors.fg
                }

                Line {
                    id: body
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: card.entry.body
                    textFormat: Text.StyledText
                    wrapMode: Text.Wrap
                    maximumLineCount: card.expanded ? 100 : 3
                    elide: Text.ElideRight
                    size: Theme.font.body
                    color: Theme.colors.grey2
                    linkColor: Theme.colors.blue
                    onLinkActivated: link => Qt.openUrlExternally(link)

                    HoverHandler {
                        enabled: body.hoveredLink !== ""
                        cursorShape: Qt.PointingHandCursor
                    }
                }

                // The `value` hint, as a thin bar.
                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.space.xs
                    visible: card.entry.progress >= 0
                    implicitHeight: 4
                    radius: Theme.radius.pill
                    color: Theme.colors.withAlpha(card.accent, 0.18)

                    Rectangle {
                        width: parent.width * card.entry.progress / 100
                        height: parent.height
                        radius: Theme.radius.pill
                        color: card.accent

                        Behavior on width {
                            Anim {}
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.space.sm
                    visible: card.entry.buttons.length > 0
                    spacing: Theme.space.xs + 2

                    Repeater {
                        model: card.entry.buttons

                        PillButton {
                            required property var modelData
                            required property int index

                            // Equal shares, whatever the labels.
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Layout.minimumWidth: 0
                            text: modelData.text
                            tint: card.accent
                            badge: card.keys && index < card.actionKeys.length ? card.actionKeys[index] : ""
                            onClicked: Notifs.activate(card.entry, modelData.id)
                        }
                    }
                }
            }
        }

        // Close, and expand when the text is cut, over the header's end.
        Row {
            id: tools

            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: Theme.space.xs
            opacity: card.hovered || card.selected ? 1 : 0
            visible: opacity > 0

            Behavior on opacity {
                Anim {
                    speed: "fast"
                }
            }

            IconButton {
                visible: card.stack > 0
                icon: "unfold_more"
                size: Theme.icon.small
                onClicked: card.unfold()
            }

            IconButton {
                visible: card.expanded || summary.truncated || body.truncated
                icon: card.expanded ? "expand_less" : "expand_more"
                size: Theme.icon.small
                onClicked: card.expanded = !card.expanded
            }

            IconButton {
                icon: "close"
                size: Theme.icon.small
                onClicked: Notifs.dismiss(card.entry)
            }
        }
    }

    // The folded cards' bottom edges, each narrower and fainter than the
    // one above, under the newest.
    Column {
        id: edges

        y: content.y + content.height
        width: card.width
        visible: card.stack > 0

        Repeater {
            model: Math.min(card.stack, 2)

            Item {
                id: edge

                required property int index

                x: Theme.space.sm * (index + 1)
                width: card.width - x * 2
                implicitHeight: 5
                clip: true

                Rectangle {
                    width: parent.width
                    height: Theme.radius.surface * 2
                    y: parent.height - height
                    radius: Theme.radius.surface
                    color: Theme.surface.card
                    opacity: 0.7 - 0.25 * edge.index
                }
            }
        }
    }
}
