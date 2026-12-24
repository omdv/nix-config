{
  config,
  lib,
  pkgs,
  ...
}: let
  # The daemon atomically replaces its config when a client changes settings.
  # Seed only a missing file, so subsequent client changes remain writable.
  seedConfig = pkgs.writeShellScript "nightlightd-seed-config" ''
    config_dir=${lib.escapeShellArg "${config.xdg.configHome}/nightlightd"}
    ${pkgs.coreutils}/bin/mkdir -p "$config_dir"
    if [ ! -e "$config_dir/config.toml" ]; then
      (set -C; printf 'gamma = 1.0\nnight_brightness = 1.0\n' > "$config_dir/config.toml")
    fi
  '';
in {
  home.packages = [pkgs.nightlightd];

  systemd.user.services = {
    nightlightd = {
      Unit = {
        Description = "Automatic X11 screen color temperature";
        After = ["graphical-session-pre.target"];
        PartOf = ["graphical-session.target"];
      };
      Service = {
        ExecStartPre = seedConfig;
        ExecStart = "${pkgs.nightlightd}/bin/nightlightd --daemon";
        Restart = "on-failure";
        RestartSec = 3;
      };
      Install.WantedBy = ["graphical-session.target"];
    };

    # --fork waits for the SNI host to register before starting the client.
    snixembed = {
      Unit = {
        Description = "StatusNotifier to XEmbed tray bridge";
        After = ["graphical-session-pre.target"];
        PartOf = ["graphical-session.target"];
      };
      Service = {
        Type = "forking";
        ExecStart = "${pkgs.snixembed}/bin/snixembed --fork";
        Environment = ["GDK_BACKEND=x11"];
        Restart = "on-failure";
        RestartSec = 3;
      };
      Install.WantedBy = ["graphical-session.target"];
    };

    nightlight-tray = {
      Unit = {
        Description = "Nightlight tray controls";
        After = ["nightlightd.service" "snixembed.service"];
        Requires = ["snixembed.service"];
        PartOf = ["graphical-session.target"];
      };
      Service = {
        ExecStart = "${pkgs.nightlightd}/bin/nightlight-tray";
        Environment = ["PATH=${pkgs.nightlightd}/bin"];
        Restart = "on-failure";
        RestartSec = 3;
      };
      Install.WantedBy = ["graphical-session.target"];
    };
  };
}
