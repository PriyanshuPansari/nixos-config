{ config, lib, ... }:

# Readeck (consume Phase 5): read-later. The web UI is on the tailnet through tailscale
# serve (:8443); the Kobo's KOReader plugin reaches it on the LAN at :8020 once
# `my.lan.koboMac` exists (back it with a DHCP reservation). consume links to it over loopback
# (services.consume.spokes.readeck).
let
	port = 8020;
	lan = config.my.lan;
	kobo = lan.koboMac or null;
	privateRanges = [
		"10.0.0.0/8" "172.16.0.0/12" "192.168.0.0/16" "100.64.0.0/10"
		"169.254.0.0/16" "fc00::/7" "fe80::/10"
	];
in
{
	# A stable session/CSRF key. The nixpkgs module rewrites config.toml on every start, so
	# the key cannot live there: it comes in through the environment.
	sops.secrets."readeck/secret-key" = { };     # openssl rand -base64 48
	sops.templates."readeck.env" = {
		restartUnits = [ "readeck.service" ];
		content = ''
			READECK_SECRET_KEY=${config.sops.placeholder."readeck/secret-key"}
		'';
	};

	services.readeck = {
		enable = true;
		environmentFile = config.sops.templates."readeck.env".path;
		settings = {
			main.log_level = "info";
			server = {
				# All interfaces so the Kobo can reach it; nftables only opens the port to it.
				host = "0.0.0.0";
				inherit port;
				# Only tailscale serve (on loopback) may set X-Forwarded-*.
				trusted_proxies = [ "127.0.0.1/32" "::1/128" ];
			};
			# The article extractor must not fetch the LAN, the router or the tailnet (SSRF).
			extractor.denied_ips = [ "127.0.0.0/8" "::1/128" "0.0.0.0/8" ] ++ privateRanges;
		};
	};

	# Same sandbox as the other fetching apps (apps.nix): no LAN, either direction, except
	# the Kobo. Loopback stays open for tailscale serve and consume's worker.
	systemd.services.readeck.serviceConfig = {
		Slice = "server.slice";
		IPAddressDeny = privateRanges;
		# Its Go resolver queries MagicDNS directly (no nscd), so let DNS through.
		# The Kobo's IP moves, so the whole LAN is allowed here; nftables below still lets
		# only the Kobo's hardware address in.
		IPAddressAllow = [ "localhost" "100.100.100.100/32" "fd7a:115c:a1e0::53/128" ] ++ lib.optional (kobo != null) lan.subnet;
	};

	networking.firewall.extraInputRules = lib.mkIf (kobo != null) ''
		iifname "${lan.lanInterface}" ip saddr ${lan.subnet} ether saddr ${kobo} tcp dport ${toString port} accept
	'';
}
