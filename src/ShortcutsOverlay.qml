import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// Every shortcut, shown with ?.
Rectangle {
    id: overlay
    signal closeRequested()

    Material.theme: Material.Dark
    Material.roundedScale: theme.radius
    color: Qt.rgba(0, 0, 0, 0.6)

    readonly property var shortcuts: [
        ["Ctrl+O", qsTr("Open a model")],
        [qsTr("Click"), qsTr("Select an element")],
        [qsTr("Drag"), qsTr("Orbit")],
        [qsTr("Right drag"), qsTr("Pan (or Shift+drag)")],
        [qsTr("Wheel"), qsTr("Zoom towards the pointer")],
        [qsTr("Double-click"), qsTr("Select and frame an element")],
        ["Space", qsTr("Frame the selection, or the whole model")],
        ["Home", qsTr("Reset the view")],
        ["1  2  3  4", qsTr("Front, side, back, and top views")],
        ["← → ↑ ↓", qsTr("Orbit")],
        ["+  −", qsTr("Zoom in and out")],
        ["I", qsTr("Show or hide properties")],
        ["T", qsTr("Show or hide the element list")],
        ["Ctrl+F", qsTr("Search elements")],
        ["PgUp  PgDn", qsTr("Show more or fewer storeys")],
        ["X", qsTr("X-ray: all, structure, MEP, architecture")],
        ["S", qsTr("Section: off, plan, X, Z")],
        ["[  ]", qsTr("Move the section plane")],
        [qsTr("Alt+drag"), qsTr("Drag the section plane")],
        ["F", qsTr("Keep the other side of the section")],
        ["Esc", qsTr("Clear the selection")],
        ["?", qsTr("Show or hide shortcuts")],
        ["Q", qsTr("Quit")],
    ]

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: overlay.closeRequested()
        onWheel: {}
    }

    Rectangle {
        id: box
        anchors.centerIn: parent
        width: Math.min(parent.width - 48, 920)
        // A tiled window is shorter than the list. The box uses the room it
        // has; the list inside scrolls instead of being clipped.
        height: Math.min(parent.height - 48, list.implicitHeight + 40)
        color: "#16161a"
        radius: theme.radius
        border.color: Qt.rgba(1, 1, 1, 0.08)
        clip: true

        // Clicks on the list must not fall through to the scrim and close it.
        MouseArea { anchors.fill: parent }

        Flickable {
            id: scroller
            anchors.fill: parent
            anchors.margins: 16
            contentWidth: width
            contentHeight: list.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {
                policy: scroller.contentHeight > scroller.height + 1 ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
            }

            Column {
                id: list
                width: scroller.width - 12
                spacing: 8

                Label {
                    text: qsTr("Shortcuts")
                    font.pixelSize: 18
                    font.weight: Font.DemiBold
                    bottomPadding: 6
                }

                Repeater {
                    model: overlay.shortcuts
                    delegate: Row {
                        required property var modelData
                        width: list.width
                        spacing: 16

                        Label {
                            width: 120
                            text: modelData[0]
                            color: theme.accent
                            font.family: "monospace"
                            font.pixelSize: 13
                            wrapMode: Text.Wrap
                        }
                        Label {
                            width: parent.width - 136
                            text: modelData[1]
                            color: Qt.rgba(1, 1, 1, 0.85)
                            font.pixelSize: 13
                            wrapMode: Text.Wrap
                        }
                    }
                }
            }
        }
    }
}
