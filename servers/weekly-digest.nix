{ config, lib, pkgs, ... }:

# "What's new" every Saturday at 10:00: new fanfiction chapters, unread Readeck articles and
# papers waiting. The ntfy message carries counts only (ntfy.sh is public); tapping it opens
# the full list, a page served on the tailnet only (tailscale.nix, :8448).
# Read-only towards the apps: it works on private copies of their databases, made the same way
# as the nightly snapshots. Test message: `systemctl start weekly-digest-test`.
let
	page = "https://${config.my.tailnet}:8448";

	# The tests run whenever this is built.
	digest = pkgs.runCommand "weekly-digest" { nativeBuildInputs = [ pkgs.python3 ]; } ''
		cp ${./weekly-digest/digest.py} digest.py
		cp ${./weekly-digest/test_digest.py} test_digest.py
		python3 -m unittest test_digest
		install -Dm444 digest.py $out/digest.py
	'';

	unit = flags: {
		description = "Weekly list of new chapters, articles and papers";
		after = [ "network-online.target" ];
		wants = [ "network-online.target" ];
		unitConfig.OnFailure = [ "notify@%n.service" ];
		serviceConfig = {
			Type = "oneshot";
			StateDirectory = "weekly-digest";
			StateDirectoryMode = "0700"; # it holds titles
			PrivateTmp = true;
			Nice = 10;
			TimeoutStartSec = "10min";
		};
		script = ''
			set -eu
			sqlite=${pkgs.sqlite}/bin/sqlite3
			$sqlite /var/lib/consume/consume.sqlite3 ".timeout 15000" ".backup /tmp/hub.db"
			$sqlite /var/lib/fiction-tracker/tracker.sqlite3 ".timeout 15000" ".backup /tmp/fiction.db"
			${pkgs.coreutils}/bin/mkdir -p "$STATE_DIRECTORY/www"
			${pkgs.python3}/bin/python3 -I ${digest}/digest.py \
				--hub /tmp/hub.db --fiction /tmp/fiction.db \
				--out "$STATE_DIRECTORY/www" --state "$STATE_DIRECTORY/last-sent" \
				--hub-url https://${config.my.tailnet} \
				--fiction-url ${config.services.fiction-tracker.environment.FICTION_TRACKER_BASE_URL} \
				--readeck-url ${config.services.consume.spokes.readeck.publicUrl} \
				--page-url ${page} --ntfy ${config.my.ntfy} ${flags}
		'';
	};
in
{
	# Exists before the first run, so tailscale serve has a directory to point at.
	systemd.tmpfiles.rules = [
		"d /var/lib/weekly-digest 0700 root root -"
		"d /var/lib/weekly-digest/www 0700 root root -"
	];

	systemd.services.weekly-digest = unit "";
	systemd.services.weekly-digest-test = unit "--test";

	systemd.timers.weekly-digest = {
		wantedBy = [ "timers.target" ];
		timerConfig = {
			OnCalendar = "Sat 10:00";
			Persistent = true;
		};
	};
}
