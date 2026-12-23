{ lib, ... }:

# hope runs all day on mains power and has no battery: nothing may put it to sleep, and a
# power cut switches it off on the spot. It has to come back by itself, with nobody at the keyboard.
{
	# Nothing can sleep it: not the keyboard's sleep key, the lid, idling or a program.
	systemd.targets = lib.genAttrs
		[ "sleep" "suspend" "hibernate" "hybrid-sleep" "suspend-then-hibernate" ]
		(_: { enable = false; });
	services.logind.settings.Login = {
		HandleSuspendKey = "ignore";
		HandleHibernateKey = "ignore";
		IdleAction = "ignore";
	};

	# The laptop's own clock restarts at 2009 whenever it loses power. Its driver used to load
	# late in the boot and put that date over the saved time; loaded first, the saved time wins
	# until the internet is back.
	boot.initrd.kernelModules = [ "rtc_cmos" ];

	# Repair the disk without asking: a question at boot means no SSH until someone answers it.
	boot.kernelParams = [ "fsck.repair=yes" ];
	# A damaged boot partition must not stop hope from starting.
	fileSystems."/boot".options = [ "nofail" ];

	# The router restarts too after a power cut: keep trying to join the Wi-Fi.
	networking.networkmanager.settings.main.autoconnect-retries-default = 0;

	# Five quick failures would leave it off for good.
	systemd.services.readeck.serviceConfig.RestartSec = 5;
}
