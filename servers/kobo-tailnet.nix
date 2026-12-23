{ config, lib, ... }:

# The Kobo away from home, over Tailscale (Priyanshu's choice, 2026-12-24). It sits beside the
# home-network rule (lan.nix koboMac), which stays. The Kobo is its own tailnet device, tagged
# tag:kobo; the tailnet policy lets it reach only hope:8801 (hub) and hope:8020 (Readeck), and
# this file opens those two ports on tailscale0 to the Kobo's tailnet address only. Sign-in is
# unchanged: the same tokens as at home.
#
# Off until the Kobo has joined: set koboAddress to its 100.x address from the admin console.
# Remove: delete this file and its import.
let
	koboAddress = null; # e.g. "100.88.12.34", the Kobo's Tailscale IPv4 address
	hub = config.services.consume.device.port;
	readeck = 8020;
in
{
	config = lib.mkIf (koboAddress != null) {
		networking.firewall.extraInputRules = ''
			iifname "tailscale0" ip saddr ${koboAddress} tcp dport { ${toString hub}, ${toString readeck} } accept
		'';
		# Readeck's sandbox denies 100.64.0.0/10; let the Kobo's tailnet address through.
		systemd.services.readeck.serviceConfig.IPAddressAllow = [ "${koboAddress}/32" ];
	};
}
