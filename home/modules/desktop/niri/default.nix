# niri's config is plain KDL in config.kdl (live-reloaded by niri on change), plus a small
# generated.kdl for the parts that depend on Nix: which shell runs, and the keys that shell owns.
{
  osConfig,
  lib,
  ...
}:
let
  desk = osConfig.my.desktop;
  vmware = osConfig.virtualisation.vmware.guest.enable;

  perShell =
    if desk.shell == "dms" then
      ''
        spawn-at-startup "dms" "run"
        binds {
            // DankMaterialShell IPC; check names with `dms ipc` if one does nothing.
            Mod+Space hotkey-overlay-title="Launcher" { spawn "dms" "ipc" "call" "spotlight" "toggle"; }
            Mod+V hotkey-overlay-title="Clipboard history" { spawn "dms" "ipc" "call" "clipboard" "toggle"; }
            Mod+Alt+L hotkey-overlay-title="Lock" { spawn "dms" "ipc" "call" "lock" "lock"; }
        }
      ''
    else
      ''
        spawn-at-startup "quickshell" "-c" "default"
        spawn-at-startup "wl-paste" "--type" "text" "--watch" "cliphist" "store"
        spawn-at-startup "wl-paste" "--type" "image" "--watch" "cliphist" "store"
        binds {
            Mod+Space hotkey-overlay-title="Launcher" { spawn "fuzzel"; }
            Mod+V hotkey-overlay-title="Clipboard history" { spawn "sh" "-c" "cliphist list | fuzzel --dmenu | cliphist decode | wl-copy"; }
            Mod+Alt+L hotkey-overlay-title="Lock" { spawn "swaylock"; }
        }
      '';
in
lib.mkIf (desk.enable && desk.compositor == "niri") {
  xdg.configFile."niri/config.kdl".source = ./config.kdl;
  xdg.configFile."niri/generated.kdl".text =
    perShell
    + lib.optionalString vmware ''
      // VMware host<->guest clipboard helper (X11 apps only).
      spawn-at-startup "/run/wrappers/bin/vmware-user-suid-wrapper"
    '';
}
