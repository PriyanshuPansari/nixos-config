// Top bar: niri workspaces | clock | AI agent status (click to open the AI panel).
import QtQuick
import QtQuick.Layouts
import Quickshell

PanelWindow {
    id: bar

    required property var modelData
    screen: modelData

    anchors {
        top: true
        left: true
        right: true
    }
    implicitHeight: 30
    color: Theme.base

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        spacing: 6

        // Workspaces on this screen.
        Repeater {
            model: Niri.workspaces.filter(ws => ws.output === bar.screen.name)

            Rectangle {
                required property var modelData
                implicitWidth: modelData.is_active ? 26 : 12
                implicitHeight: 12
                radius: 6
                color: modelData.is_active ? Theme.accent : Theme.surface

                MouseArea {
                    anchors.fill: parent
                    onClicked: Niri.focusWorkspace(parent.modelData.idx)
                }
            }
        }

        Item { Layout.fillWidth: true }

        Text {
            text: Qt.formatDateTime(clock.date, "ddd d MMM  HH:mm")
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 13
        }

        Item { Layout.fillWidth: true }

        AgentPill {}
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }
}
