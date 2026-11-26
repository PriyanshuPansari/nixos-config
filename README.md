# nixos-config

| Host | What | nixpkgs | Config |
|---|---|---|---|
| `hope` | Old laptop: self-hosted apps + Hyprland desktop (live) | 26.05 | `hosts/hope`, `servers/`, `home/profiles/hope.nix` |
| `vm` | VMware test bed for the new desktop | unstable | `hosts/vm` |
| `legion` | Lenovo Legion laptop (planned) | unstable | `hosts/legion` |

## Layout
```
flake.nix
hosts/<host>/            host switches, hardware, disk layout
modules/nixos/           shared system modules behind my.* options
  desktop/               my.desktop.{enable,compositor,shell}: niri | hyprland, quickshell | dms
  hardware/              NVIDIA PRIME offload
home/                    Home Manager for the desktop hosts
  modules/               cli, terminal (kitty), browser (firefox, qutebrowser), editor, ai
  modules/desktop/       niri KDL config, Quickshell shell (QML)
servers/                 hope's self-hosted services (unchanged)
docs/VM.md               testing in VMware from Windows
docs/AI.md               the Claude Code / Codex integration plan
```

## Desktop
- **niri:** scrolling-tiling compositor.
- **Quickshell:** our own bar and widgets. Set `my.desktop.shell = "dms"` for a complete ready-made shell instead.
- **kitty:** terminal.
- **Neovim + Zed:** editors.
- **Firefox (+Tridactyl) + qutebrowser:** browsers.
- **Claude Code and Codex:** in a Mod+A side panel, with a status pill in the bar.
