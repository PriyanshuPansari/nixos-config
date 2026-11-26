// Entry point: one bar per screen. Services (Niri, AgentStatus) are singletons in this folder.
import QtQuick
import Quickshell

ShellRoot {
    Variants {
        model: Quickshell.screens

        Bar {}
    }
}
