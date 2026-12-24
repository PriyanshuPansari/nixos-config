{ config, lib, pkgs, ... }:

# Alerts go to an ntfy.sh topic (random name in sops); subscribe to it in the ntfy app.
# Messages carry only the unit/device name, never log lines: ntfy.sh topics are public
# to anyone who learns the name.
let
	topicFile = config.sops.secrets."ntfy/topic".path;

	ntfy = pkgs.writeShellScript "ntfy" ''
		# usage: ntfy <title> <message> [ok] [url to open when tapped]
		# Problems get a warning sign at high priority; with "ok" as the third argument the
		# message is good news: a green tick at low priority.
		# The URL goes through curl's stdin config so the topic never appears in argv, and the
		# response is discarded because it echoes the topic into the journal.
		if [ "''${3:-}" = ok ]; then tags=white_check_mark; prio=low; else tags=warning; prio=high; fi
		printf 'url = "https://ntfy.sh/%s"\n' "$(cat ${topicFile})" |
			exec ${pkgs.curl}/bin/curl -K - -fsS -o /dev/null -m 20 --retry 3 \
				-H "Title: $1" -H "Tags: $tags" -H "Priority: $prio" ''${4:+-H "Click: $4"} -d "$2"
	'';

	smartNotify = pkgs.writeShellScript "smartd-ntfy" ''
		exec ${ntfy} "hope: SMART warning on $SMARTD_DEVICE" "$SMARTD_FAILTYPE"
	'';
in
{
	# The alert sender, for other modules: `''${config.my.ntfy} "<title>" "<message>" [ok] [url]`.
	options.my.ntfy = lib.mkOption {
		type = lib.types.path;
		readOnly = true;
	};

	config = {
	my.ntfy = ntfy;

	sops.secrets."ntfy/topic" = { };

	# Add `OnFailure = [ "notify@%n.service" ]` to a unit to get alerted when it fails.
	systemd.services."notify@" = {
		description = "Send an ntfy alert that %i failed";
		serviceConfig.Type = "oneshot";
		scriptArgs = "%i";
		script = ''${ntfy} "hope: $1 failed" "Check: journalctl -u $1"'';
	};

	services.smartd = {
		enable = true;
		notifications.wall.enable = false;
		# Short self-test daily at 02:00, long test Saturdays at 03:00.
		defaults.autodetected = "-a -o on -s (S/../.././02|L/../../6/03) -m <nomailer> -M exec ${smartNotify}";
	};

	# fiction-tracker keeps running when a site login expires or every fetch fails, so unit
	# failure alerts never fire for it. Ask the app and alert when the state changes, with
	# a reminder every 3 days while it stays broken. Messages carry counts only.
	systemd.services.fiction-tracker-watch = {
		description = "Alert when fiction-tracker cannot update stories";
		after = [ "fiction-tracker.service" ];
		unitConfig.OnFailure = [ "notify@%n.service" ];
		serviceConfig = {
			Type = "oneshot";
			StateDirectory = "fiction-tracker-watch";
		};
		path = [ pkgs.curl pkgs.jq pkgs.coreutils ];
		script = ''
			set -eu
			state_file=/var/lib/fiction-tracker-watch/state
			url=${config.services.fiction-tracker.environment.FICTION_TRACKER_BASE_URL}
			# The app being down is the unit-failure alert's job, not this one's.
			json=$(curl -fsS -m 10 http://127.0.0.1:${toString config.services.fiction-tracker.port}/health/sources) || exit 0
			total=$(jq -r .stories <<<"$json"); auth=$(jq -r .auth_required <<<"$json"); err=$(jq -r .error <<<"$json")
			if [ "$auth" -gt 0 ]; then state=login
			elif [ "$total" -gt 0 ] && [ "$err" -eq "$total" ]; then state=failing
			else state=ok; fi

			old=ok; since=0
			[ -s "$state_file" ] && read -r old since < "$state_file"
			now=$(date +%s)
			if [ "$state" = "$old" ] && { [ "$state" = ok ] || [ $((now - since)) -lt 259200 ]; }; then exit 0; fi
			case "$state" in
				login) ${ntfy} "hope: fiction-tracker login expired" "$auth of $total stories cannot update until the site login is renewed: $url/settings/qq" ;;
				failing) ${ntfy} "hope: fiction-tracker cannot fetch" "All $total stories are failing to update. Open $url" ;;
				ok) ${ntfy} "hope: fiction-tracker recovered" "Stories are updating again." ok ;;
			esac
			echo "$state $now" > "$state_file"
		'';
	};
	systemd.timers.fiction-tracker-watch = {
		wantedBy = [ "timers.target" ];
		timerConfig = {
			OnBootSec = "10min";
			OnUnitActiveSec = "30min";
		};
	};

	# The same for the consume hub: a feed or a spoke (Readeck, fiction-tracker, Jellyfin) whose
	# login expired is parked as auth_required while the hub keeps running. Ask the hub (as the
	# consume user, through consume-admin) and alert when that changes, with a reminder every
	# 3 days while something still needs signing in. Plain `error` health is not alerted on:
	# feeds fail now and then and back off on their own, so it would only be noise. Counts
	# only (`consume health --json` has no titles or URLs).
	systemd.services.consume-feeds-watch = {
		description = "Alert when consume feeds need signing in again";
		after = [ "consume-worker.service" ];
		unitConfig.OnFailure = [ "notify@%n.service" ];
		serviceConfig = {
			Type = "oneshot";
			StateDirectory = "consume-feeds-watch";
		};
		path = [ pkgs.jq pkgs.coreutils ];
		script = ''
			set -eu
			state_file=''${STATE_DIRECTORY:-/var/lib/consume-feeds-watch}/state
			url=${config.services.consume.baseUrl}/subscriptions
			# The hub being down or not set up yet is the unit-failure alerts' job, not this one's.
			json=$(${config.services.consume.healthCommand}) || exit 0
			auth=$(jq -er .auth_required <<<"$json") || exit 0
			if [ "$auth" -gt 0 ]; then state=login; else state=ok; fi

			old=ok; since=0
			[ -s "$state_file" ] && read -r old since < "$state_file"
			now=$(date +%s)
			if [ "$state" = "$old" ] && { [ "$state" = ok ] || [ $((now - since)) -lt 259200 ]; }; then exit 0; fi
			case "$state" in
				login)
					if [ "$auth" -eq 1 ]; then what="1 feed needs"; else what="$auth feeds need"; fi
					${ntfy} "hope: $what signing in again" "The hub's Subscriptions page shows which; renew the login, then press Retry or Sync now." "" "$url" ;;
				ok) ${ntfy} "hope: feeds signed in again" "No feed or spoke needs signing in any more." ok ;;
			esac
			echo "$state $now" > "$state_file"
		'';
	};
	systemd.timers.consume-feeds-watch = {
		wantedBy = [ "timers.target" ];
		timerConfig = {
			OnBootSec = "10min";
			OnUnitActiveSec = "30min";
		};
	};

	systemd.services = {
		consume-migrate.unitConfig.OnFailure = [ "notify@%n.service" ];
		consume-web.unitConfig.OnFailure = [ "notify@%n.service" ];
		consume-worker.unitConfig.OnFailure = [ "notify@%n.service" ];
		fiction-tracker.unitConfig.OnFailure = [ "notify@%n.service" ];
		gate-lab.unitConfig.OnFailure = [ "notify@%n.service" ];
		paper-server.unitConfig.OnFailure = [ "notify@%n.service" ];
		sqlite-snapshot.unitConfig.OnFailure = [ "notify@%n.service" ];
		readeck.unitConfig.OnFailure = [ "notify@%n.service" ];
	};

	# Disk filling up: alert once when / passes 90%, again daily while it stays there, and
	# once when it drops back.
	systemd.services.disk-space-watch = {
		description = "Alert when the root disk is nearly full";
		unitConfig.OnFailure = [ "notify@%n.service" ];
		serviceConfig = {
			Type = "oneshot";
			StateDirectory = "disk-space-watch";
		};
		path = [ pkgs.coreutils ];
		script = ''
			set -eu
			state_file=/var/lib/disk-space-watch/state
			used=$(df --output=pcent / | tail -1 | tr -dc 0-9)
			avail=$(df -h --output=avail / | tail -1 | tr -d " ")
			if [ "$used" -ge 90 ]; then state=full; else state=ok; fi
			old=ok; since=0
			[ -s "$state_file" ] && read -r old since < "$state_file"
			now=$(date +%s)
			if [ "$state" = "$old" ] && { [ "$state" = ok ] || [ $((now - since)) -lt 86400 ]; }; then exit 0; fi
			case "$state" in
				full) ${ntfy} "hope: disk $used% full" "Only $avail left on /." ;;
				ok) ${ntfy} "hope: disk space OK again" "$used% used, $avail free." ok ;;
			esac
			echo "$state $now" > "$state_file"
		'';
	};
	systemd.timers.disk-space-watch = {
		wantedBy = [ "timers.target" ];
		timerConfig = {
			OnBootSec = "15min";
			OnUnitActiveSec = "1h";
		};
	};

	# Daily "still alive" at 09:00: if this does not arrive, hope (or its network) is down.
	# Counts and dates only, never log lines.
	systemd.services.hope-heartbeat = {
		description = "Daily ntfy status message from hope";
		unitConfig.OnFailure = [ "notify@%n.service" ];
		serviceConfig.Type = "oneshot";
		path = [ pkgs.coreutils pkgs.systemd pkgs.findutils ];
		script = ''
			set -eu
			days=$(( $(cut -d. -f1 /proc/uptime) / 86400 ))
			used=$(df --output=pcent / | tail -1 | tr -dc 0-9)
			failed=$(systemctl --failed --no-legend --plain | wc -l)
			last=$(find /var/backup/sqlite -name 'consume-2*.db' -printf '%TF\n' | sort | tail -1)
			msg="Up $days days. Disk $used% used. Failed services: $failed. Last nightly copy: ''${last:-none}."
			if [ "$failed" -gt 0 ]; then
				${ntfy} "hope: alive, $failed service(s) failed" "$msg"
			else
				${ntfy} "hope: all good" "$msg" ok
			fi
		'';
	};
	systemd.timers.hope-heartbeat = {
		wantedBy = [ "timers.target" ];
		timerConfig = {
			OnCalendar = "09:00";
			Persistent = true;
		};
	};
	};
}
