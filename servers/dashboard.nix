{ config, lib, pkgs, ... }:

# hope's built-in screen shows one page: clock, what's being read, counts, server state.
# Cage (a Wayland kiosk) runs a full-screen browser on virtual terminal 7 at boot. Terminal 1
# keeps its text login: Ctrl+Alt+F1 to log in (and start Hyprland), Ctrl+Alt+F7 to come back.
#
# The page is a local file and the browser has no network at all, so nothing is served, no
# port opens and there is no sign-in on the screen. dashboard-data writes the numbers every
# minute from read-only views of the databases (dashboard/collect.py).
# The browser's log: journalctl _UID=391 (it runs in a login session, not under the unit).
# None of these units can end up "failed": a broken dashboard must not make hope-update roll back.
let
	uid = 391;
	vt = "7";
	home = "/run/dashboard-kiosk"; # in memory; the browser keeps nothing
	offFrom = 1; # the screen is off from 01:00...
	offUntil = 7; # ...until 07:00
	gpu = "/dev/dri/by-path/pci-0000:00:02.0-card"; # Intel; leaves the second (Radeon) GPU asleep

	backlight = "/sys/class/backlight/intel_backlight";

	services = [
		"consume-web.service,consume-worker.service=Hub"
		"fiction-tracker.service=Fiction tracker"
		"readeck.service=Readeck"
		"gate-lab.service=Practice lab"
		"tailscaled.service=Tailscale"
		"sshd.service=SSH"
	];

	# The tests run whenever this is built.
	collect = pkgs.runCommand "dashboard-collect" { nativeBuildInputs = [ pkgs.python3 ]; } ''
		cp ${./dashboard/collect.py} collect.py
		cp ${./dashboard/test_collect.py} test_collect.py
		cp ${./weekly-digest/digest.py} digest.py
		python3 -m unittest test_collect
		install -Dm444 -t $out collect.py digest.py
	'';

	browser = pkgs.writeShellScript "dashboard-browser" ''
		export HOME=${home} # the login session resets it
		export PATH=${lib.makeBinPath [ pkgs.coreutils ]}
		exec ${pkgs.google-chrome}/bin/google-chrome-stable \
			--ozone-platform=wayland --kiosk --incognito "--app=file://${./dashboard/index.html}#off=${toString offFrom}-${toString offUntil}" --user-data-dir="$HOME/profile" \
			--no-first-run --no-default-browser-check --noerrdialogs --password-store=basic \
			--disable-background-networking --disable-component-update --disable-sync \
			--disable-breakpad --disable-pinch
	'';

	kiosk = pkgs.writeShellScript "dashboard-kiosk" ''
		card=$(${pkgs.coreutils}/bin/readlink -e ${gpu}) && export WLR_DRM_DEVICES=$card
		# Cage gives up after 10 s on a terminal that isn't in front, so wait for ours to be.
		until [ "$(</sys/class/tty/tty0/active)" = tty${vt} ]; do ${pkgs.coreutils}/bin/sleep 1; done
		# -s: allow switching terminals from the keyboard.
		exec ${pkgs.cage}/bin/cage -s -- ${browser}
	'';

	# Backlight off during the night hours, but only while the dashboard is in front: on any
	# other terminal the light comes back within a second. (Switching the output off in Cage
	# instead makes the browser crash.) The page goes black at the same hours.
	night = pkgs.writeShellScript "dashboard-night" ''
		light=''${BACKLIGHT:-${backlight}}/bl_power # 0 is on, 4 is off
		case ''${1:-} in on) echo 0 > "$light"; exit ;; esac
		while :; do
			printf -v hour '%(%-H)T' -1
			want=0
			if [ "$hour" -ge ${toString offFrom} ] && [ "$hour" -lt ${toString offUntil} ] &&
				[ "$(</sys/class/tty/tty0/active)" = tty${vt} ]; then want=4; fi
			[ "$(<"$light")" = "$want" ] || echo "$want" > "$light"
			${pkgs.coreutils}/bin/sleep 1
		done
	'';

	# Bring the dashboard to the front once per boot. Never again after that: a restarting
	# dashboard must not pull the screen away from someone using terminal 1.
	toFront = pkgs.writeShellScript "dashboard-to-front" ''
		[ -e /run/dashboard-shown ] && exit 0
		: > /run/dashboard-shown
		exec ${pkgs.kbd}/bin/chvt ${vt}
	'';
in
{
	users.users.dashboard = {
		inherit uid;
		isSystemUser = true;
		group = "dashboard";
		description = "Dashboard on the built-in screen";
	};
	users.groups.dashboard.gid = uid;

	hardware.graphics.enable = lib.mkDefault true;
	security.polkit.enable = true; # without it Ctrl+Alt+F1 is refused

	security.pam.services.dashboard.startSession = true;

	# Its login session lives here, not in the service's own group, so the limits go here.
	systemd.slices."user-${toString uid}".sliceConfig = {
		MemoryHigh = "900M";
		MemoryMax = "1200M";
		CPUWeight = 20;
	};

	systemd.services.dashboard = {
		description = "Dashboard on the built-in screen";
		wantedBy = [ "multi-user.target" ];
		after = [ "systemd-user-sessions.service" "systemd-logind.service" "getty@tty1.service" "dashboard-data.service" ];
		wants = [ "systemd-logind.service" ];
		startLimitIntervalSec = 0; # keep trying, never "failed"
		serviceConfig = {
			ExecStartPre = "+-${toFront}";
			ExecStart = kiosk;
			# Chrome crashes whenever its only output goes, which is each time someone switches
			# to another terminal, so a restart is part of coming back: keep it quick.
			Restart = "always";
			RestartSec = 5;
			LimitCORE = 0;
			TimeoutStopSec = 10;
			User = "dashboard";
			PAMName = "dashboard";
			TTYPath = "/dev/tty${vt}";
			TTYReset = true;
			TTYVHangup = true;
			# No TTYVTDisallocate: Ctrl+Alt+F7 only reaches a terminal that exists.
			StandardInput = "tty-fail";
			StandardOutput = "journal";
			StandardError = "journal";
			OOMScoreAdjust = 900; # first to go when memory runs out
			RuntimeDirectory = "dashboard-kiosk";
			RuntimeDirectoryMode = "0700";
			PrivateNetwork = true;
			PrivateTmp = true;
			ProtectSystem = "full";
			InaccessiblePaths = [ "-/home" "-/root" "-/var/lib" "-/var/backup" ];
		};
	};

	systemd.services.dashboard-night = {
		description = "Turn the dashboard's screen off at night";
		wantedBy = [ "multi-user.target" ];
		startLimitIntervalSec = 0;
		serviceConfig = {
			ExecStart = night;
			ExecStopPost = "-${night} on"; # never leave the screen dark
			Restart = "always";
			RestartSec = 30;
			CapabilityBoundingSet = "";
			ProtectSystem = "strict";
			ProtectHome = true;
			PrivateNetwork = true;
			NoNewPrivileges = true;
		};
	};

	systemd.services.dashboard-data = {
		description = "Numbers for the dashboard";
		startLimitIntervalSec = 0;
		serviceConfig = {
			Type = "oneshot";
			ExecStart = "-" + lib.escapeShellArgs ([
				"${pkgs.coreutils}/bin/timeout" "40" # a systemd timeout would count as failed
				"${pkgs.python3}/bin/python3" "-I" "${collect}/collect.py"
				"--digest" "${collect}/digest.py"
				"--hub" "/var/lib/consume/consume.sqlite3"
				"--fiction" "/var/lib/fiction-tracker/tracker.sqlite3"
				"--backups" "/var/backup/sqlite"
				"--out" "/run/dashboard/data.js"
			] ++ lib.concatMap (s: [ "--service" s ]) services);
			Group = "dashboard";
			UMask = "0027"; # it holds book titles
			RuntimeDirectory = "dashboard";
			RuntimeDirectoryMode = "0750";
			RuntimeDirectoryPreserve = true;
			TimeoutStartSec = 60;
			Nice = 10;
			LogLevelMax = "notice"; # no "Starting..." line every minute
			# Reads everything it needs, writes only its own file.
			CapabilityBoundingSet = [ "CAP_DAC_READ_SEARCH" ];
			ProtectSystem = "strict";
			ProtectHome = true;
			PrivateNetwork = true;
			PrivateTmp = true;
			NoNewPrivileges = true;
		};
		path = [ config.systemd.package ];
	};
	systemd.timers.dashboard-data = {
		wantedBy = [ "timers.target" ];
		timerConfig = {
			OnBootSec = "5s";
			OnUnitInactiveSec = "60s";
			AccuracySec = "5s";
		};
	};
}
