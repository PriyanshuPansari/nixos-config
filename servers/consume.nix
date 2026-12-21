{ config, pkgs, ... }:

{
	# The owner login is an email address; it stays in sops because this repo is public.
	sops.secrets."consume/owner-login" = { };
	sops.templates."consume.env" = {
		owner = "consume";
		restartUnits = [ "consume-web.service" ];
		content = ''
			CONSUME_OWNER_LOGIN=${config.sops.placeholder."consume/owner-login"}
		'';
	};

	# The CLI client only; it talks to the device port with a token.
	environment.systemPackages = [
		(pkgs.writeShellScriptBin "consume" ''exec ${config.services.consume.package}/bin/consume "$@"'')
	];

	services.consume = {
		enable = true;
		ownerLogin = "overridden-by-environment-file";
		baseUrl = "https://${config.my.tailnet}";
		environmentFile = config.sops.templates."consume.env".path;
	};
}
