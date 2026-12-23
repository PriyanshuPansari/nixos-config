{ config, lib, pkgs, ... }:

{
	# The owner login is an email address; it stays in sops because this repo is public.
	sops.secrets."consume/owner-login" = { };
	sops.secrets."consume/tmdb-key" = { };
	# A Readeck API token (bookmarks:read + bookmarks:write) made in Readeck's UI. The worker
	# reads it as a systemd credential at start, so restart it when the value changes.
	sops.secrets."consume/spoke-tokens/readeck".restartUnits = [ "consume-worker.service" ];
	sops.templates."consume.env" = {
		owner = "consume";
		restartUnits = [ "consume-web.service" "consume-worker.service" ];
		content = ''
			CONSUME_OWNER_LOGIN=${config.sops.placeholder."consume/owner-login"}
			CONSUME_TMDB_KEY=${config.sops.placeholder."consume/tmdb-key"}
		'';
	};

	# The CLI client only; it talks to the device port with a token.
	environment.systemPackages = [
		# consume-import <source> <path> [flags]: the hub's sandbox cannot read /home or other
		# apps' state, so stage a copy under /var/lib/consume/import first. SQLite sources are
		# copied with .backup so a live database is read consistently.
		(pkgs.writeShellScriptBin "consume-import" ''
			set -eu
			if [ "$(id -u)" != 0 ]; then exec /run/wrappers/bin/sudo "$0" "$@"; fi
			[ $# -ge 2 ] || { echo "usage: consume-import <source> <path> [flags]" >&2; exit 2; }
			source=$1 src=$(${pkgs.coreutils}/bin/realpath "$2"); shift 2
			stage=/var/lib/consume/import/$source
			${pkgs.coreutils}/bin/rm -rf "$stage"
			${pkgs.coreutils}/bin/install -d -m 0700 -o consume -g consume /var/lib/consume/import "$stage"
			case "$src" in
				*.sqlite3|*.sqlite|*.db)
					dest=$stage/$(${pkgs.coreutils}/bin/basename "$src")
					${pkgs.sqlite}/bin/sqlite3 "$src" ".backup '$dest'" ;;
				*)
					dest=$stage/$(${pkgs.coreutils}/bin/basename "$src")
					${pkgs.coreutils}/bin/cp -r --no-preserve=mode,ownership "$src" "$dest" ;;
			esac
			${pkgs.coreutils}/bin/chown -R consume:consume "$stage"
			status=0
			consume-admin import "$source" "$dest" "$@" || status=$?
			${pkgs.coreutils}/bin/rm -rf "$stage"
			exit $status
		'')
		(pkgs.writeShellScriptBin "consume" ''exec ${config.services.consume.package}/bin/consume "$@"'')
	];

	services.consume = {
		enable = true;
		ownerLogin = "overridden-by-environment-file";
		baseUrl = "https://${config.my.tailnet}";
		environmentFile = config.sops.templates."consume.env".path;
		# consume-mcp at /etc/profiles/per-user/undead/bin/consume-mcp (Claude Code, Codex).
		mcp.users = [ "undead" ];
		# Phase 3: `systemctl start consume-import-legacy@paper-server` copies paper-server's
		# papers, lists and PDFs into the hub (idempotent). Remove after paper-server is retired.
		legacyImport.paperServer.stateDir = "/var/lib/paper-server";
		# Phase 4: link fiction-tracker (pull its change feed every 5 minutes; deep links).
		spokes.fiction-tracker = {
			url = "http://127.0.0.1:${toString config.services.fiction-tracker.port}";
			publicUrl = config.services.fiction-tracker.environment.FICTION_TRACKER_BASE_URL;
			tokenFile = config.sops.secrets."fiction-tracker/hub-token".path;
		};
		# Phase 7 (OPDS): KOReader on the Kobo reads http://<my.lan.hope>:8801/opds over plain HTTP
		# with an `opds` token (Basic auth). Opens the device port to the Kobo only; the token,
		# not the IP allow-list, is the control (ARCHITECTURE.md 7.5).
		# Opened below by the Kobo's hardware address instead of an IP (its IP keeps moving).
		device.allowFrom = [ ];
		# Searchable handwriting: ink2text, installed by hand in /var/lib/ink-reader (root:consume,
		# 750; the model learned from private handwriting, so it stays out of every repository).
		# Swap versions by pointing current at another folder; the hub re-reads every page.
		inkReader.command = "${pkgs.python3.withPackages (p: [ p.numpy p.onnxruntime ])}/bin/python /var/lib/ink-reader/current/read_ink.py";
		# Phase 5: link Readeck (pull bookmarks, progress, labels, highlights; save captured
		# articles) with an API token made in Readeck.
		spokes.readeck = {
			url = "http://127.0.0.1:8020";
			publicUrl = "https://${config.my.tailnet}:8443";
			tokenFile = config.sops.secrets."consume/spoke-tokens/readeck".path;
		};
	};

	networking.firewall.extraInputRules = lib.mkIf (config.my.lan ? koboMac) ''
		iifname "${config.my.lan.lanInterface}" ip saddr ${config.my.lan.subnet} ether saddr ${config.my.lan.koboMac} tcp dport ${toString config.services.consume.device.port} accept
	'';
}
