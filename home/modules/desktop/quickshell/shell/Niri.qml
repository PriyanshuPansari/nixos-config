// niri IPC service. Widgets use this instead of calling `niri msg` themselves, so a Hyprland
// backend can be added later behind the same properties.
pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    // [{ id, idx, name, output, is_active, is_focused, active_window_id }]
    property var workspaces: []

    function refresh() {
        list.running = true;
    }

    function focusWorkspace(idx) {
        Quickshell.execDetached(["niri", "msg", "action", "focus-workspace", String(idx)]);
    }

    Process {
        id: list
        command: ["niri", "msg", "--json", "workspaces"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.workspaces = JSON.parse(text).sort((a, b) => a.idx - b.idx);
                } catch (e) {
                    console.warn("niri workspaces:", e);
                }
            }
        }
    }

    // One JSON object per line; re-read the workspace list on any workspace event.
    Process {
        command: ["niri", "msg", "--json", "event-stream"]
        running: true
        stdout: SplitParser {
            onRead: line => {
                if (line.startsWith('{"Workspace'))
                    root.refresh();
            }
        }
    }

    Component.onCompleted: refresh()
}
