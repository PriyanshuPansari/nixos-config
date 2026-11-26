# AI layer, phase 1 (works today, no custom code):
#  * programs.mcp is the single list of MCP servers; Claude Code and Codex both read it.
#  * Mod+A (niri) toggles a kitty side panel holding a tmux session with `claude` and `codex`,
#    both signed in with your subscriptions (`claude` -> /login, `codex login`, once, by hand).
#  * Both CLIs report their state (working / waiting / done) to $XDG_RUNTIME_DIR/agent-status.json,
#    which the Quickshell bar shows as a status pill.
# Phase 2 adds a desktop MCP server (niri windows, clipboard, screenshots); phase 3 replaces the
# terminal panel with a native Quickshell sidebar talking to an ACP daemon. See docs/AI.md.
{ pkgs, ... }:
let
  # agent-status <agent> <state>: write the status file the bar watches.
  agentStatus = pkgs.writeShellApplication {
    name = "agent-status";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      out="''${XDG_RUNTIME_DIR:-/tmp}/agent-status.json"
      jq -nc --arg agent "$1" --arg state "$2" --arg ts "$(date +%s)" \
        '{agent: $agent, state: $state, ts: ($ts | tonumber)}' >"$out.tmp"
      mv "$out.tmp" "$out"
    '';
  };

  # The tmux session shown in the side panel: one window per agent.
  aiSession = pkgs.writeShellApplication {
    name = "ai-session";
    runtimeInputs = [ pkgs.tmux ];
    text = ''
      if ! tmux has-session -t ai 2>/dev/null; then
        tmux new-session -d -s ai -n claude -c "$HOME" claude
        tmux new-window -t ai -n codex -c "$HOME" codex
        tmux select-window -t ai:claude
      fi
      exec tmux attach-session -t ai
    '';
  };

  # Toggle the panel. The first call starts it; later calls show/hide the same instance.
  aiPanel = pkgs.writeShellApplication {
    name = "ai-panel";
    runtimeInputs = [ pkgs.kitty ];
    text = ''exec kitten quick-access-terminal ${aiSession}/bin/ai-session'';
  };
in
{
  programs.mcp = {
    enable = true;
    servers = {
      # NixOS options/packages lookup, so the agents can check option names instead of guessing.
      # Disabled 2026-11-26: mcp-nixos depends on fastmcp-slim, marked broken on nixos-unstable.
      # nixos.command = "${pkgs.mcp-nixos}/bin/mcp-nixos";
    };
  };

  programs.claude-code = {
    enable = true;
    enableMcpIntegration = true;
    settings.hooks = {
      UserPromptSubmit = [
        { hooks = [ { type = "command"; command = "agent-status claude working"; } ]; }
      ];
      Notification = [
        { hooks = [ { type = "command"; command = "agent-status claude waiting"; } ]; }
      ];
      Stop = [
        { hooks = [ { type = "command"; command = "agent-status claude done"; } ]; }
      ];
    };
  };

  programs.codex = {
    enable = true;
    enableMcpIntegration = true;
    # Codex runs this after each finished turn.
    settings.notify = [
      "agent-status"
      "codex"
      "done"
    ];
  };

  xdg.configFile."kitty/quick-access-terminal.conf".text = ''
    edge right
    columns 96
    hide_on_focus_loss no
    background_opacity 0.94
  '';

  home.packages = [
    agentStatus
    aiSession
    aiPanel
  ];
}
