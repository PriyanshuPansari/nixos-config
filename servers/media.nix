{ config, lib, pkgs, ... }:

# Video and film (consume Phase 6): Jellyfin plays it, consume-dl saves YouTube videos.
#
# Everything lives in one disk image mounted at /srv/media. The image is the limit: video can
# never take more than its size from the disk the databases and nightly copies are on.
# Jellyfin is on the tailnet only (tailscale serve :8445 -> 8096); no firewall port is opened.
let
	sizeGB = 450;                  # films and shows ~150, YouTube at most youtubeGB
	youtubeGB = 300;
	hostFreeGB = 100;              # no download starts with less than this free on /
	image = "/var/lib/media-disk.img";
	media = "/srv/media";
	spool = "/var/spool/consume-dl";
	user = "undead";               # adds the films
	jellyfin = config.services.jellyfin;

	privateRanges = [
		"10.0.0.0/8" "172.16.0.0/12" "192.168.0.0/16" "100.64.0.0/10"
		"169.254.0.0/16" "fc00::/7" "fe80::/10"
	];
	magicDNS = [ "100.100.100.100/32" "fd7a:115c:a1e0::53/128" ]; # see apps.nix

	# Libraries, written once before Jellyfin's first start: the setup page then only asks for
	# a user. Changes made later in Jellyfin's own settings win.
	libraries = {
		Films = { type = "movies"; paths = [ "${media}/movies" ]; };
		Shows = { type = "tvshows"; paths = [ "${media}/shows" ]; };
		YouTube = { type = "homevideos"; paths = [ "${media}/youtube/cache" "${media}/youtube/keep" ]; };
	};
	libraryDir = name: lib: pkgs.runCommand "jellyfin-library-${name}" { } ''
		mkdir $out
		touch $out/${lib.type}.collection
		${pkgs.lib.concatMapStrings (p: ''
			printf %s ${p} > $out/${builtins.replaceStrings [ "/" ] [ "-" ] (pkgs.lib.removePrefix "${media}/" p)}.mblink
		'') lib.paths}
		cat > $out/options.xml <<-XML
		<?xml version="1.0" encoding="utf-8"?>
		<LibraryOptions xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">
		  <Enabled>true</Enabled>
		  <EnableRealtimeMonitor>true</EnableRealtimeMonitor>
		  <EnableChapterImageExtraction>false</EnableChapterImageExtraction>
		  <EnableTrickplayImageExtraction>false</EnableTrickplayImageExtraction>
		  <SaveLocalMetadata>false</SaveLocalMetadata>
		  <PathInfos>
		    ${pkgs.lib.concatMapStrings (p: "<MediaPathInfo><Path>${p}</Path></MediaPathInfo>") lib.paths}
		  </PathInfos>
		</LibraryOptions>
		XML
	'';

	consumeDl = pkgs.writeShellScript "consume-dl" ''
		exec ${pkgs.python3}/bin/python3 -I ${./media/consume_dl.py} "$@"
	'';
	saveVideo = pkgs.writeShellScriptBin "save-video" ''
		exec ${pkgs.python3}/bin/python3 -I ${./media/save_video.py} "$@"
	'';
in
{
	# ---- the disk ----------------------------------------------------------------------
	systemd.services.media-disk = {
		description = "Create and check the video disk image";
		unitConfig.OnFailure = [ "notify@%n.service" ];
		path = [ pkgs.e2fsprogs pkgs.coreutils ];
		serviceConfig = {
			Type = "oneshot";
			RemainAfterExit = true;
			TimeoutStartSec = "30min"; # a real repair of a big disk is slow
		};
		script = ''
			set -eu
			if [ ! -e ${image} ]; then
				# Sparse: it takes space on / only as videos arrive.
				rm -f ${image}.part
				truncate -s ${toString sizeGB}G ${image}.part
				chmod 600 ${image}.part
				mkfs.ext4 -q -m 0 -T largefile -L media ${image}.part
				sync ${image}.part
				mv ${image}.part ${image}
			fi
			# Never while it is mounted (a switch can run this again).
			if ${pkgs.util-linux}/bin/mountpoint -q ${media}; then exit 0; fi
			# After a power cut: replay the journal, fix what is safe to fix. 1 = repaired.
			e2fsck -p ${image} || [ $? -eq 1 ]
		'';
	};

	# Not in fstab: hope must start with or without its videos.
	systemd.mounts = [ {
		description = "Video disk";
		what = image;
		where = media;
		type = "ext4";
		# discard: deleting a video gives its space back to /.
		options = "loop,noatime,nodev,nosuid,noexec,discard";
		requires = [ "media-disk.service" ];
		after = [ "media-disk.service" ];
		wantedBy = [ "multi-user.target" ];
		conflicts = [ "umount.target" ];
		before = [ "umount.target" ];
		unitConfig.DefaultDependencies = false;
	} ];

	systemd.services.media-folders = {
		description = "Folders on the video disk";
		wantedBy = [ "multi-user.target" ];
		unitConfig = {
			RequiresMountsFor = media;
			AssertPathIsMountPoint = media;
		};
		serviceConfig = {
			Type = "oneshot";
			RemainAfterExit = true;
		};
		path = [ pkgs.coreutils ];
		# Group media reads, one owner writes.
		script = ''
			chmod 755 ${media}
			install -d -m 2750 -o ${user} -g media ${media}/movies ${media}/shows
			install -d -m 2750 -o consume-dl -g media ${media}/youtube ${media}/youtube/cache ${media}/youtube/keep
			install -d -m 700 -o consume-dl -g consume-dl ${media}/youtube/.incoming
			install -d -m 755 ${media}/cache
			# Jellyfin skips a library folder with nothing in it and then never watches it, so
			# the first film would not show up. Any file will do.
			for d in movies shows youtube/cache youtube/keep; do
				echo "Jellyfin only watches this folder while something is in it. Leave this file here." > ${media}/$d/read-me.txt
				chmod 644 ${media}/$d/read-me.txt
			done
			install -d -m 700 -o jellyfin -g jellyfin ${jellyfin.cacheDir}
		'';
	};

	users.groups = { media = { }; consume-dl = { }; };
	users.users = {
		consume-dl = { isSystemUser = true; group = "consume-dl"; extraGroups = [ "media" ]; };
		jellyfin.extraGroups = [ "media" ];
		${user}.extraGroups = [ "media" "consume-dl" ];
	};

	# ---- Jellyfin ----------------------------------------------------------------------
	services.jellyfin = {
		enable = true;
		# Conversions and thumbnails count towards the limit too.
		cacheDir = "${media}/cache/jellyfin";
		# The Intel chip (UHD 620): it has no AV1, and its Quick Sync needs a retired library,
		# so VA-API. The Radeon stays asleep.
		hardwareAcceleration = {
			enable = true;
			type = "vaapi";
			device = "/dev/dri/by-path/pci-0000:00:02.0-render";
		};
		transcoding = {
			enableHardwareEncoding = true;
			throttleTranscoding = true;
			enableToneMapping = false; # needs OpenCL, which this chip only has through a legacy driver
			hardwareDecodingCodecs = {
				h264 = true; hevc = true; hevc10bit = true; mpeg2 = true; vc1 = true; vp8 = true; vp9 = true;
			};
		};
	};
	hardware.graphics.extraPackages = [ pkgs.intel-media-driver ];

	systemd.services.jellyfin = {
		requires = [ "media-folders.service" ];
		after = [ "media-folders.service" ];
		unitConfig = {
			OnFailure = [ "notify@%n.service" ];
			AssertPathIsMountPoint = media;
		};
		environment.LIBVA_DRIVER_NAME = "iHD";
		preStart = lib.mkBefore ''
			root=${jellyfin.dataDir}/root/default
			if [ ! -e "$root" ]; then
				mkdir -p "$root"
				${lib.concatStrings (lib.mapAttrsToList (name: l: ''
					cp -r --no-preserve=mode ${libraryDir name l} "$root/${name}"
				'') libraries)}
			fi
		'';
		serviceConfig = {
			Slice = "server.slice";
			MemoryHigh = "1500M";
			ProtectHome = true;
			# Fetches film posters from the internet; no LAN, either direction. Loopback is
			# tailscale serve.
			IPAddressDeny = privateRanges;
			IPAddressAllow = [ "localhost" ] ++ magicDNS;
			RestartSec = 5;
		};
	};

	# What you have watched is worth a nightly copy; the videos are not in it. Separate from
	# snapshots.nix so a missing Jellyfin can never stop the copies of the other databases.
	systemd.services.jellyfin-snapshot = {
		description = "Snapshot Jellyfin's database";
		unitConfig = {
			OnFailure = [ "notify@%n.service" ];
			ConditionPathExists = "${jellyfin.dataDir}/data/jellyfin.db";
		};
		serviceConfig = {
			Type = "oneshot";
			IOSchedulingClass = "idle";
			Nice = 10;
		};
		path = [ pkgs.sqlite pkgs.coreutils ];
		script = ''
			set -eu
			out=/var/backup/sqlite/jellyfin
			rm -f $out.part $out.part-journal
			sqlite3 ${jellyfin.dataDir}/data/jellyfin.db ".timeout 15000" ".backup $out.part"
			test "$(sqlite3 $out.part 'PRAGMA integrity_check')" = ok
			sync $out.part
			mv $out.part $out-$(date +%F).db
		'';
	};
	systemd.timers.jellyfin-snapshot = {
		wantedBy = [ "timers.target" ];
		timerConfig = { OnCalendar = "03:45"; Persistent = true; };
	};

	# ---- consume-dl: the only thing that writes youtube/ -----------------------------------
	# A job is a JSON file in queue/; the answer is a file of the same name in done/.
	systemd.tmpfiles.rules = [
		"d ${spool} 2770 consume-dl consume-dl -"
		"d ${spool}/queue 2770 consume-dl consume-dl -"
		"d ${spool}/done 2770 consume-dl consume-dl 30d"
	];
	systemd.paths.consume-dl = {
		wantedBy = [ "multi-user.target" ];
		pathConfig.PathExistsGlob = "${spool}/queue/*.json";
	};
	systemd.services.consume-dl = {
		description = "Save YouTube videos for offline watching";
		requires = [ "media-folders.service" ];
		after = [ "media-folders.service" "network-online.target" ];
		wants = [ "network-online.target" ];
		unitConfig = {
			OnFailure = [ "notify@%n.service" ];
			AssertPathIsMountPoint = media;
		};
		path = [ (import ./media/yt-dlp.nix { inherit pkgs lib; }) pkgs.ffmpeg-headless ];
		environment = {
			CONSUME_DL_SPOOL = spool;
			CONSUME_DL_MEDIA = "${media}/youtube";
			CONSUME_DL_MAX_GB = toString youtubeGB;
			CONSUME_DL_HOST_FREE_GB = toString hostFreeGB;
			HOME = "/tmp";
		};
		serviceConfig = {
			Type = "oneshot";
			ExecStart = consumeDl;
			User = "consume-dl";
			Group = "consume-dl";
			UMask = "0027";
			Slice = "server.slice";
			MemoryMax = "1500M";
			CPUWeight = 20;
			Nice = 10;
			IOSchedulingClass = "idle";
			# Runs YouTube's own JavaScript (in Deno): no LAN, no loopback, no databases.
			IPAddressDeny = [ "localhost" ] ++ privateRanges;
			IPAddressAllow = magicDNS;
			NoNewPrivileges = true;
			PrivateTmp = true;
			PrivateDevices = true;
			ProtectSystem = "strict";
			ProtectHome = true;
			ReadWritePaths = [ "${media}/youtube" spool ];
			InaccessiblePaths = [ "-/var/lib/consume" "-/var/backup" "-/run/secrets" ];
			ProtectKernelTunables = true;
			ProtectKernelModules = true;
			ProtectKernelLogs = true;
			ProtectControlGroups = true;
			ProtectClock = true;
			ProtectHostname = true;
			ProtectProc = "invisible";
			RestrictNamespaces = true;
			RestrictRealtime = true;
			LockPersonality = true;
			CapabilityBoundingSet = "";
			RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
			SystemCallArchitectures = "native";
			SystemCallFilter = [ "@system-service" "~@privileged" "@chown" ]; # chown: hands files to group media
		};
	};

	environment.systemPackages = [ saveVideo ];
}
