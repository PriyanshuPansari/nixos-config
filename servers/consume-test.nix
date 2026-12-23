{ config, lib, pkgs, consume-test, ... }:

# A separate TEST hub for the new Kobo reader: try Sync (/notes, /opds, /get, /kosync)
# against made-up data without touching the real hub. Importing this file turns it on;
# removing it = revert the commit that added it, switch, then `sudo rm -rf /var/lib/consume-test`.
#
# - Code: the `consume-test` flake input (~/consume, branch `replaces`); refresh it with
#   `nix flake update consume-test`.
# - Fully apart from the real hub: own user, own state (/var/lib/consume-test), no access to
#   /var/lib/consume, no sops secrets, no spokes (Readeck, fiction-tracker), no ink reader.
# - Only the device listener (bearer/Basic tokens only) on 0.0.0.0:8802, opened by nftables
#   on the LAN to two hardware addresses: Priyanshu's PC (my.lan.pcMac) and the Kobo
#   (my.lan.koboMac). No identity-header web listener is bound at all (CONSUME_WEB_PORT
#   names a port nothing listens on), so no header can log anyone in.
# - Sign-ins are made-up secrets chosen on the PC, never generated or printed here: put
#   {"notes_token": "...", "kosync_user": "kobo-test", "kosync_token": "..."} in
#   /home/undead/.config/consume-test/seed.json (mode 600). systemd (as root) hands it to
#   consume-test-seed as a credential; the seed mints `test-notes` (notes,opds,get) and
#   `test-progress` (kosync, that user) through files, so the secrets reach no command
#   line and no journal. Tokens already there (by name) are left alone, so every start
#   is safe. Without the file the hub starts with no tokens (the seed unit is skipped).
#   Changing a secret later: `consume token revoke` it first (as consume-test), or remove
#   /var/lib/consume-test and start again.
let
	port = 8802;
	unusedWebPort = 8803; # nothing binds it: the identity header is never trusted here
	stateDir = "/var/lib/consume-test";
	seedFile = "/home/undead/.config/consume-test/seed.json";
	system = pkgs.stdenv.hostPlatform.system;
	package = consume-test.packages.${system}.default;
	lan = config.my.lan;
	macs = lib.filter (m: m != null) [ (lan.pcMac or null) (lan.koboMac or null) ];

	environment = {
		CONSUME_DATA_DIR = stateDir;
		CONSUME_OWNER_LOGIN = "nobody@test-hub.invalid";
		CONSUME_BASE_URL = "http://127.0.0.1:${toString unusedWebPort}";
		CONSUME_WEB_PORT = toString unusedWebPort;
		CONSUME_DEVICE_PORT = toString port;
		CONSUME_PDFJS_DIR = "${consume-test.packages.${system}.pdfjs}";
		CONSUME_PDFTOTEXT = "${pkgs.poppler-utils}/bin/pdftotext";
	};

	# The same sandbox as the real hub's units (consume's nix/module.nix).
	hardening = {
		User = "consume-test";
		Group = "consume-test";
		WorkingDirectory = stateDir;
		StateDirectory = "consume-test";
		StateDirectoryMode = "0700";
		Slice = "server.slice";
		UMask = "0077";
		NoNewPrivileges = true;
		PrivateTmp = true;
		PrivateDevices = true;
		ProtectSystem = "strict";
		ProtectHome = true;
		ProtectKernelTunables = true;
		ProtectKernelModules = true;
		ProtectKernelLogs = true;
		ProtectControlGroups = true;
		ProtectClock = true;
		ProtectHostname = true;
		ProtectProc = "invisible";
		ProcSubset = "pid";
		RestrictNamespaces = true;
		RestrictRealtime = true;
		RestrictSUIDSGID = true;
		LockPersonality = true;
		CapabilityBoundingSet = "";
		RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
		SystemCallArchitectures = "native";
		SystemCallFilter = [ "@system-service" "~@privileged" ];
		# Belt and braces: the test hub never reaches the real hub's data.
		InaccessiblePaths = [ "-/var/lib/consume" "-/run/secrets" ];
	};

	# Create (first start only) or migrate the database. A test hub may create its own.
	setup = pkgs.writeShellScript "consume-test-setup" ''
		set -eu
		if [ -e ${stateDir}/consume.sqlite3 ]; then
			${package}/bin/consume migrate
		else
			${package}/bin/consume init
		fi
	'';

	# Mint the two tokens from the seed credential. jq writes each secret to a file in the
	# unit's private /tmp (umask 077); consume reads the file and prints nothing secret.
	seed = pkgs.writeShellScript "consume-test-seed" ''
		set -eu
		PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.jq ]}
		cred=$CREDENTIALS_DIRECTORY/seed
		work=$(mktemp -d)
		trap 'rm -rf "$work"' EXIT
		field() { jq -r --arg k "$1" '.[$k] // empty | strings' "$cred" 2>/dev/null > "$work/$1" || : ; }
		field notes_token
		field kosync_token
		user=$(jq -r '.kosync_user // empty | strings' "$cred" 2>/dev/null || :)
		if [ -s "$work/notes_token" ]; then
			${package}/bin/consume token new --name test-notes --scopes notes,opds,get \
				--plaintext-file "$work/notes_token"
		else
			echo "seed.json has no notes_token (or is not JSON): no test-notes token."
		fi
		if [ -s "$work/kosync_token" ] && [ -n "$user" ]; then
			${package}/bin/consume token new --name test-progress --scopes kosync \
				--kosync-user "$user" --plaintext-file "$work/kosync_token"
		else
			echo "seed.json lacks kosync_token or kosync_user: no test-progress token."
		fi
	'';
in
{
	users.users.consume-test = {
		isSystemUser = true;
		group = "consume-test";
		home = stateDir;
	};
	users.groups.consume-test = { };

	systemd.services.consume-test-setup = {
		description = "consume TEST hub: create or migrate the database";
		after = [ "local-fs.target" ];
		inherit environment;
		serviceConfig = hardening // {
			Type = "oneshot";
			RemainAfterExit = true;
			ExecStart = setup;
		};
	};

	# Skipped (and only that is logged) when the seed file does not exist.
	systemd.services.consume-test-seed = {
		description = "consume TEST hub: make the PC's made-up sign-ins into tokens";
		after = [ "consume-test-setup.service" ];
		requires = [ "consume-test-setup.service" ];
		unitConfig.ConditionPathExists = seedFile;
		inherit environment;
		serviceConfig = hardening // {
			Type = "oneshot";
			RemainAfterExit = true;
			LoadCredential = [ "seed:${seedFile}" ];
			ExecStart = seed;
		};
	};

	systemd.services.consume-test-device = {
		description = "consume TEST hub: device API (/notes, /opds, /get, /kosync) on :${toString port}";
		wantedBy = [ "multi-user.target" ];
		wants = [ "network-online.target" "consume-test-seed.service" ];
		after = [ "network-online.target" "consume-test-setup.service" "consume-test-seed.service" ];
		requires = [ "consume-test-setup.service" ];
		inherit environment;
		serviceConfig = hardening // {
			Type = "simple";
			ExecStart = "${package}/bin/hypercorn consume.asgi:app --bind 0.0.0.0:${toString port}";
			Restart = "on-failure";
			RestartSec = 5;
		};
	};

	# Jobs (KOReader hashes, housekeeping). No network beyond loopback: the test hub fetches
	# nothing from the internet, the LAN or the tailnet.
	systemd.services.consume-test-worker = {
		description = "consume TEST hub: background worker (no network)";
		wantedBy = [ "multi-user.target" ];
		after = [ "consume-test-setup.service" ];
		requires = [ "consume-test-setup.service" ];
		inherit environment;
		serviceConfig = hardening // {
			Type = "simple";
			ExecStart = "${package}/bin/consume-worker";
			Restart = "on-failure";
			RestartSec = 5;
			IPAddressDeny = "any";
			IPAddressAllow = "localhost";
		};
	};

	# The PC and the Kobo only, by Wi-Fi hardware address, like the real hub's 8801 rule.
	networking.firewall.extraInputRules = lib.mkIf (macs != [ ]) ''
		iifname "${lan.lanInterface}" ip saddr ${lan.subnet} ether saddr { ${lib.concatStringsSep ", " macs} } tcp dport ${toString port} accept
	'';
}
