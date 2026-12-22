{ config, pkgs, ... }:

# Alerts go to an ntfy.sh topic (random name in sops); subscribe to it in the ntfy app.
# Messages carry only the unit/device name, never log lines: ntfy.sh topics are public
# to anyone who learns the name.
let
	topicFile = config.sops.secrets."ntfy/topic".path;

	ntfy = pkgs.writeShellScript "ntfy" ''
		# usage: ntfy <title> <message>
		# The URL goes through curl's stdin config so the topic never appears in argv, and the
		# response is discarded because it echoes the topic into the journal.
		printf 'url = "https://ntfy.sh/%s"\n' "$(cat ${topicFile})" |
			exec ${pkgs.curl}/bin/curl -K - -fsS -o /dev/null -m 20 --retry 3 \
				-H "Title: $1" -H "Tags: warning" -d "$2"
	'';

	smartNotify = pkgs.writeShellScript "smartd-ntfy" ''
		exec ${ntfy} "hope: SMART warning on $SMARTD_DEVICE" "$SMARTD_FAILTYPE"
	'';
in
{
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
				ok) ${ntfy} "hope: fiction-tracker recovered" "Stories are updating again." ;;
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

	systemd.services = {
		consume-migrate.unitConfig.OnFailure = [ "notify@%n.service" ];
		consume-web.unitConfig.OnFailure = [ "notify@%n.service" ];
		consume-worker.unitConfig.OnFailure = [ "notify@%n.service" ];
		fiction-tracker.unitConfig.OnFailure = [ "notify@%n.service" ];
		gate-lab.unitConfig.OnFailure = [ "notify@%n.service" ];
		paper-server.unitConfig.OnFailure = [ "notify@%n.service" ];
		sqlite-snapshot.unitConfig.OnFailure = [ "notify@%n.service" ];
	};
}
