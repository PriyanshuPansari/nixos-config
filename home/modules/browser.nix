# Firefox (+ Tridactyl for qutebrowser-style keys) as the main browser, qutebrowser kept for
# keyboard-only reading. Video decodes on the Intel iGPU via VA-API so the NVIDIA GPU can sleep.
{ pkgs, ... }:
{
  programs.firefox = {
    enable = true;
    nativeMessagingHosts = [ pkgs.tridactyl-native ];
    # Install the Tridactyl add-on once from addons.mozilla.org; it is kept across rebuilds.
    # (Declarative add-ons need the NUR firefox-addons input; add it when the profile settles.)
    profiles.default = {
      isDefault = true;
      settings = {
        "media.ffmpeg.vaapi.enabled" = true;
        "media.hardware-video-decoding.force-enabled" = true;
        "widget.use-xdg-desktop-portal.file-picker" = 1;
        "browser.aboutConfig.showWarning" = false;
        "browser.tabs.closeWindowWithLastTab" = false;
      };
    };
  };

  programs.qutebrowser = {
    enable = true;
    settings = {
      colors.webpage.preferred_color_scheme = "dark";
      content.blocking.method = "both";
    };
  };

  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "text/html" = "firefox.desktop";
      "x-scheme-handler/http" = "firefox.desktop";
      "x-scheme-handler/https" = "firefox.desktop";
    };
  };
}
