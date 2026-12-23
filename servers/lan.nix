{ lib, ... }:

# The only place LAN addresses live. Back each one with a DHCP reservation on the router.
{
	options.my.lan = lib.mkOption {
		type = lib.types.attrsOf lib.types.str;
		readOnly = true;
	};

	config.my.lan = {
		subnet = "192.168.1.0/24";
		router = "192.168.1.1";
		hope = "192.168.1.8"; # wlp3s0 dc:a2:66:4c:2a:3b, reserved on the router
		# The Kobo is let in by its Wi-Fi hardware address: the router keeps moving its IP
		# (.10, .14, .12, .19 on 2026-12-23). Old IP-based setup: ~/kobo-firewall-backup-2026-12-24.
		koboMac = "a4:3c:d7:55:56:34";
		# Priyanshu's Windows PC (Wi-Fi; at .4 on 2026-12-24): only the test hub (consume-test.nix) lets it in.
		pcMac = "f4:28:9d:5f:24:a9";
		lanInterface = "wlp3s0";
	};
}
