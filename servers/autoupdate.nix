{ config, lib, pkgs, ... }:

# Weekly security update, Sundays 05:30 (away from the 03:30 snapshots and Saturday's long
# SMART test). As undead, in ~/.nixos-config: refresh the upstream inputs only (not the
# local app repos), build, and commit flake.lock if the build works. Then as root: switch
# to the new system, check that nothing failed, and switch back to the exact previous
# system if anything did. No reboot. Every outcome sends an ntfy alert.
# Skips (and says so) when the repo has uncommitted changes, so a half-done edit never ships.
let
	repo = "/home/undead/.nixos-config";
	inputs = "nixpkgs nixpkgs-unstable home-manager sops-nix";
	ntfy = config.my.ntfy;
	as-user = cmd: ''${pkgs.util-linux}/bin/runuser -u undead -- ${pkgs.bash}/bin/bash -lc ${lib.escapeShellArg cmd}'';
in
{
	systemd.services.hope-update = {
		description = "Weekly NixOS security update with automatic rollback";
		unitConfig.OnFailure = [ "notify@%n.service" ];
		serviceConfig = {
			Type = "oneshot";
			Nice = 10;
			IOSchedulingClass = "idle";
			TimeoutStartSec = "3h";
		};
		path = [ pkgs.git pkgs.nix pkgs.nixos-rebuild pkgs.coreutils pkgs.systemd ];
		script = ''
			set -u
			alert() { ${ntfy} "hope: $1" "$2" "''${3:-}"; }

			if [ -n "$(${as-user "git -C ${repo} status --porcelain"})" ]; then
				alert "update skipped" "${repo} has uncommitted changes; nothing was updated."
				exit 0
			fi

			before=$(readlink -f /run/current-system)
			old_rev=$(${as-user "cd ${repo} && nix flake metadata --json | ${pkgs.jq}/bin/jq -r .locks.nodes.nixpkgs.locked.rev"} | cut -c1-7)

			if ! ${as-user "cd ${repo} && nix flake update ${inputs} && nixos-rebuild build --flake .#hope --out-link /tmp/hope-update-result"} > /tmp/hope-update.log 2>&1; then
				${as-user "git -C ${repo} checkout -- flake.lock"}
				alert "update build failed" "Nothing changed. Log: /tmp/hope-update.log"
				exit 0
			fi

			new=$(readlink -f /tmp/hope-update-result)
			if [ "$new" = "$before" ]; then
				${as-user "git -C ${repo} checkout -- flake.lock"}
				alert "update: nothing new" "Already up to date." ok
				exit 0
			fi
			new_rev=$(${as-user "cd ${repo} && nix flake metadata --json | ${pkgs.jq}/bin/jq -r .locks.nodes.nixpkgs.locked.rev"} | cut -c1-7)

			ok=1
			nix-env -p /nix/var/nix/profiles/system --set "$new" && "$new/bin/switch-to-configuration" switch || ok=0
			sleep 60
			failed=$(systemctl --failed --no-legend --plain | wc -l)
			[ "$failed" -eq 0 ] || ok=0

			if [ "$ok" = 1 ]; then
				${as-user "cd ${repo} && git commit -qm 'auto-update: nixpkgs ${"$"}{0}..${"$"}{1}' -- flake.lock" } "$old_rev" "$new_rev" || true
				alert "updated" "nixpkgs $old_rev -> $new_rev; all services running." ok
			else
				nix-env -p /nix/var/nix/profiles/system --set "$before"
				"$before/bin/switch-to-configuration" switch
				${as-user "git -C ${repo} checkout -- flake.lock"}
				alert "update rolled back" "$failed unit(s) failed on nixpkgs $new_rev; back on the previous system."
			fi
		'';
	};

	systemd.timers.hope-update = {
		wantedBy = [ "timers.target" ];
		timerConfig = {
			OnCalendar = "Sun 05:30";
			Persistent = true;
			RandomizedDelaySec = "10min";
		};
	};
}
