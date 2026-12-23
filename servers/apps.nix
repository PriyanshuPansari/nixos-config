{ config, ... }:

let
	secret = owner: {
		inherit owner;
		restartUnits = [ "${owner}.service" ];
	};
	ph = config.sops.placeholder;

	# Services that fetch untrusted URLs must not reach the router or LAN (SSRF, DNS
	# rebinding). glibc resolves through nscd's socket, but after one failure there it asks the
	# DNS server directly for its next 100 lookups, so MagicDNS must be reachable too:
	# otherwise a short DNS outage keeps lookups failing for hours.
	magicDNS = [ "100.100.100.100/32" "fd7a:115c:a1e0::53/128" ];
	sandboxed = {
		Slice = "server.slice";
		IPAddressDeny = [
			"10.0.0.0/8" "172.16.0.0/12" "192.168.0.0/16" "100.64.0.0/10"
			"169.254.0.0/16" "fc00::/7" "fe80::/10"
		];
		IPAddressAllow = magicDNS;
	};
in
{
	sops = {
		defaultSopsFile = ../secrets/servers.yaml;
		age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

		secrets = {
			"fiction-tracker/username" = secret "fiction-tracker";
			"fiction-tracker/password" = secret "fiction-tracker";
			"fiction-tracker/feed-token" = secret "fiction-tracker";
			# Shared with consume (services.consume.spokes.fiction-tracker.tokenFile): the hub
			# pulls fiction-tracker's /api/hub/v1 with it. consume-worker reads it as a systemd
			# credential (root, at start), so restart it too when the value changes.
			"fiction-tracker/hub-token" = {
				owner = "fiction-tracker";
				restartUnits = [ "fiction-tracker.service" "consume-worker.service" ];
			};
			"paper-server/device-token" = secret "paper-server";
		};

		templates."fiction-tracker.env" = {
			owner = "fiction-tracker";
			restartUnits = [ "fiction-tracker.service" ];
			content = ''
				FICTION_TRACKER_USERNAME=${ph."fiction-tracker/username"}
				FICTION_TRACKER_PASSWORD=${ph."fiction-tracker/password"}
				FICTION_TRACKER_FEED_TOKEN=${ph."fiction-tracker/feed-token"}
				FICTION_TRACKER_HUB_TOKEN=${ph."fiction-tracker/hub-token"}
			'';
		};

		templates."paper-server.env" = {
			owner = "paper-server";
			restartUnits = [ "paper-server.service" ];
			content = ''
				PAPER_SERVER_DEVICE_TOKEN=${ph."paper-server/device-token"}
			'';
		};
	};

	services.fiction-tracker = {
		enable = true;
		host = "127.0.0.1";
		openFirewall = false;
		environmentFile = config.sops.templates."fiction-tracker.env".path;
		environment = {
			FICTION_TRACKER_BASE_URL = "https://${config.my.tailnet}:8444";
			FICTION_TRACKER_POLL_MINUTES = "45";
			# Download chapter text ahead for every story, one page a minute (app/prefetch.py):
			# each story's next 10 unread, its last 5 read, then up to 100 unread.
			FICTION_TRACKER_PREFETCH_ALL = "true";
		};
	};

	services.paper-server = {
		enable = true;
		host = "127.0.0.1";
		openFirewall = false;
		environmentFile = config.sops.templates."paper-server.env".path;
		environment.PAPER_SERVER_MAX_UPLOAD_MB = "200";
	};

	# State is one JSON file; the server keeps its own daily backups.
	services.gate-lab = {
		enable = true;
		host = "127.0.0.1";
		openFirewall = false;
	};

	# Retired: it never held data. Its feed code moves into consume in Phase 4.
	services.site-shelf.enable = false;

	# Reachable only through tailscale serve on loopback (IPAddressDeny also blocks inbound LAN).
	systemd.services.fiction-tracker.serviceConfig = sandboxed;
	systemd.services.paper-server.serviceConfig = sandboxed;
	# Has the same LAN block, from its own module.
	systemd.services.consume-worker.serviceConfig.IPAddressAllow = magicDNS;
	# Fetches nothing; sandboxed for server.slice and the same LAN block.
	systemd.services.gate-lab.serviceConfig = sandboxed;
}
