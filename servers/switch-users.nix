{ ... }:

# `nixos-rebuild switch` also reloads each logged-in user's own services. It asks every user
# logind knows, but a system account such as `dashboard` gets a light session (class
# "user-light", systemd 258+) that has no service manager and no bus. The switch then ended
# with "Failed to open dbus connection" and exit status 4 although all was well, and
# hope-update (autoupdate.nix) would have rolled back every update because of it.
#
# So: skip users that have no bus. If nixpkgs changes this code, the build only warns and the
# tool is the stock one again.
{
	nixpkgs.overlays = [ (final: prev: {
		switch-to-configuration-ng = prev.switch-to-configuration-ng.overrideAttrs (old: {
			postPatch = (old.postPatch or "") + ''
				substituteInPlace src/main.rs --replace-warn \
					'eprintln!("reloading user units for {name}...");' \
					'if !Path::new(&runtime_path).join("bus").exists() {
						eprintln!("not reloading user units for {name}: no user service manager");
						continue;
					}
					eprintln!("reloading user units for {name}...");'
			'';
		});
	}) ];
}
