{ config, lib, pkgs, ... }:

# Video and film, second half: the hub (consume) reads what was watched in Jellyfin, and its
# "Make offline" button writes requests into consume-dl's spool. Take this file out and the
# hub simply loses both; media.nix keeps working on its own.
let
	keyFile = "/var/lib/jellyfin-hub-key/key";
	jellyfin = config.services.jellyfin;
	db = "${jellyfin.dataDir}/data/jellyfin.db";
in
{
	services.consume = {
		spokes.jellyfin = {
			url = "http://127.0.0.1:8096";
			publicUrl = "https://${config.my.tailnet}:8445";
			inherit keyFile;
		};
		downloads.spool = "/var/spool/consume-dl";
	};

	# The hub's key for Jellyfin is made here, on this machine, so there is nothing to copy by
	# hand. The hub only waits for the file: it starts whether or not Jellyfin does.
	systemd.services.jellyfin-hub-key = {
		description = "Make the hub's Jellyfin key";
		requiredBy = [ "consume-worker.service" ];
		before = [ "consume-worker.service" ];
		unitConfig.OnFailure = [ "notify@%n.service" ];
		serviceConfig = {
			Type = "oneshot";
			RemainAfterExit = true;
			UMask = "0077";
			StateDirectory = "jellyfin-hub-key";
			StateDirectoryMode = "0700";
		};
		path = [ pkgs.coreutils ];
		script = ''
			set -eu
			[ -s ${keyFile} ] && exit 0
			head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' > ${keyFile}.part
			mv ${keyFile}.part ${keyFile}
		'';
	};

	# Tells Jellyfin about it: the same row its own "API keys" page writes. Removing the key on
	# that page unlinks the hub until this runs again (next start).
	systemd.services.jellyfin-hub-link = {
		description = "Register the hub's key in Jellyfin";
		wantedBy = [ "jellyfin.service" ];
		requires = [ "jellyfin-hub-key.service" ];
		after = [ "jellyfin.service" "jellyfin-hub-key.service" ];
		partOf = [ "jellyfin.service" ];
		unitConfig.OnFailure = [ "notify@%n.service" ];
		serviceConfig = {
			Type = "oneshot";
			RemainAfterExit = true;
			User = jellyfin.user;
			Group = jellyfin.group;
			LoadCredential = "key:${keyFile}";
			TimeoutStartSec = "10min";
			Slice = "server.slice";
			ProtectHome = true;
			IPAddressDeny = "any";
			IPAddressAllow = "localhost";
			NoNewPrivileges = true;
		};
		path = [ pkgs.sqlite pkgs.coreutils pkgs.curl ];
		script = ''
			set -eu
			key=$(cat "$CREDENTIALS_DIRECTORY/key")
			case "$key" in *[!0-9a-f]*|"") echo "bad key file" >&2; exit 1;; esac
			# Jellyfin makes the table on its first start.
			until [ "$(sqlite3 -readonly ${db} "select count(*) from sqlite_master where name = 'ApiKeys'" 2>/dev/null)" = 1 ]; do
				sleep 2
			done
			printf '%s\n' ".timeout 15000" \
				"insert into ApiKeys (DateCreated, DateLastActivity, Name, AccessToken) select datetime('now'), datetime('now'), 'consume hub', '$key' where not exists (select 1 from ApiKeys where AccessToken = '$key');" \
				| sqlite3 -bail ${db}
			# One scan per start, so every library folder is watched from here on (it answers 503
			# until Jellyfin is up).
			printf 'header = "Authorization: MediaBrowser Token=\\"%s\\""\n' "$key" \
				| curl -sS -f -K - --retry 60 --retry-delay 2 --retry-all-errors -m 10 -o /dev/null -X POST http://127.0.0.1:8096/Library/Refresh
		'';
	};
}
