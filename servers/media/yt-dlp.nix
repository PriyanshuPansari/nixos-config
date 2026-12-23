{ pkgs, lib }:

# YouTube changed its player in autumn 2026 and the yt-dlp in the locked nixpkgs only half
# follows (slow downloads, missing formats). This is the version nixos-26.05 has now. Once
# the weekly update brings it or a newer one, this file does nothing and can go.
if lib.versionAtLeast pkgs.yt-dlp.version "2026.12.12" then pkgs.yt-dlp else
let
	python = pkgs.python3.override {
		self = python;
		packageOverrides = final: _: {
			# The published wheel: building it from source needs 280 MB of JavaScript packages.
			yt-dlp-ejs = final.buildPythonPackage {
				pname = "yt-dlp-ejs";
				version = "0.9.0";
				format = "wheel";
				src = pkgs.fetchurl {
					url = "https://files.pythonhosted.org/packages/96/5b/283da7401a1450e3da44781dc95c6877ffb66769094e4cccf2a3f5443a66/yt_dlp_ejs-0.9.0-py3-none-any.whl";
					sha256 = "26645e3c6ef8cf9fe1ecd99fbbc56c4e2571ee00d0e405bf042b8ceeed55659b";
				};
				pythonImportsCheck = [ "yt_dlp_ejs" ];
			};
		};
	};
in
(pkgs.yt-dlp.override { python3Packages = python.pkgs; }).overridePythonAttrs (_: rec {
	version = "2026.12.12";
	src = pkgs.fetchFromGitHub {
		owner = "yt-dlp"; repo = "yt-dlp"; tag = version;
		hash = "sha256-5cO2Eoym8PiAx0fk77C59Yrlk2+YcVaSwNdH7OT4Vzg=";
	};
})
