# AI in the desktop

The goal is Claude Code and Codex built into the desktop UI, using the ChatGPT and Claude subscriptions. Local models come later.

## Phase 1 (done in this branch)
- **MCP list:** `programs.mcp.servers` in `home/modules/ai.nix` is the one MCP list. Claude Code and Codex both get it via `enableMcpIntegration`.
- **Side panel:** **Mod+A** toggles a kitty side panel (`kitten quick-access-terminal`). It runs a tmux session `ai` with a `claude` window and a `codex` window, so you get the full TUI of both.
- **Status pill:**
  - Claude Code hooks (`UserPromptSubmit`/`Notification`/`Stop`) and Codex `notify` run `agent-status`.
  - `agent-status` writes `$XDG_RUNTIME_DIR/agent-status.json`.
  - The Quickshell bar shows it as a pill: yellow = working, red = waiting for you, green = done.
- **Login:** one time, by hand: `claude` → `/login`, and `codex login`. Tokens live in `~/.claude` and `~/.codex`, never in the Nix store.

## Phase 2: desktop MCP server
Write a small stdio MCP server with these tools:
- niri windows and workspaces (list, focus)
- the focused window
- clipboard get and set
- a screenshot (grim/slurp)
- notify

Mark actions that spawn, close or type as destructive. Add it to `programs.mcp.servers`; both agents then get it.

## Phase 3: native Quickshell sidebar
```
Quickshell panel (QML) <-- Unix socket, NDJSON --> agentd (systemd --user)
                                                   |- claude-agent-acp  (CLAUDE_CODE_EXECUTABLE = nixpkgs claude)
                                                   |- codex app-server (or codex-acp)
                                                   '- later: local models via an ACP agent (OpenCode/Goose) or Codex + Ollama
```
- **agentd:** speaks the Agent Client Protocol to each agent. It sends chat, tool calls, diffs and permission requests to the panel.
- **The panel:** chat view, approve/deny bar, agent switcher, working-directory picker, and "pop out" (`claude --resume <id>` in kitty).
- **Pinning:** pin the adapter versions in the flake; both only publish preview builds.
- **Policy, re-checked 2026-11:** signing the unmodified `claude` binary in with your own plan, for your own use, is allowed. Agent SDK / `claude -p` usage counts against your plan limits. Anthropic changed this twice in 2026, so re-read their support article before relying on it.

## Editors
- **Neovim, planned:** nixvim with claudecode.nvim (runs the real `claude`) and codecompanion.nvim (Codex over ACP, local models later).
- **Zed:** Codex works through ACP. Run Claude Code as a terminal thread.
