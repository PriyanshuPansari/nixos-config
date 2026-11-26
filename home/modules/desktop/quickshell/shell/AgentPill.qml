// Shows what Claude Code / Codex are doing (written by the agent-status hook script).
// Click: toggle the AI side panel.
import QtQuick
import Quickshell

Rectangle {
    readonly property color stateColor: ({
        working: Theme.yellow,
        waiting: Theme.red,
        done: Theme.green
    })[AgentStatus.state] ?? Theme.surface

    implicitWidth: label.implicitWidth + 20
    implicitHeight: 20
    radius: 10
    color: Theme.surface
    border.color: stateColor
    border.width: 1

    Text {
        id: label
        anchors.centerIn: parent
        text: AgentStatus.agent === "" ? "AI" : `${AgentStatus.agent}: ${AgentStatus.state}`
        color: parent.stateColor === Theme.surface ? Theme.text : parent.stateColor
        font.family: Theme.font
        font.pixelSize: 12
    }

    MouseArea {
        anchors.fill: parent
        onClicked: Quickshell.execDetached(["ai-panel"])
    }
}
