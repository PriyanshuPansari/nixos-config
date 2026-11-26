// Reads $XDG_RUNTIME_DIR/agent-status.json ({agent, state, ts}), written by `agent-status`
// from Claude Code hooks and Codex's notify command (home/modules/ai.nix).
pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property string agent: ""
    property string state: "idle"

    FileView {
        id: file
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/agent-status.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const s = JSON.parse(text());
                root.agent = s.agent ?? "";
                root.state = s.state ?? "idle";
            } catch (e) {}
        }
    }

    // The writer replaces the file (rename), which can drop the watch; poll as a fallback.
    Timer {
        interval: 2000
        running: true
        repeat: true
        onTriggered: file.reload()
    }
}
