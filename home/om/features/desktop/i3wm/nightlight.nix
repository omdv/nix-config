{
  config,
  lib,
  pkgs,
  ...
}: let
  trayGtkConfig = pkgs.writeTextDir "gtk-3.0/gtk.css" ''
    tooltip label {
      font-family: "${config.fontProfiles.monospace.family}";
      font-size: 10pt;
    }
  '';

  # The daemon atomically replaces its config when a client changes settings.
  # Seed only a missing file, so subsequent client changes remain writable.
  seedConfig = pkgs.writeShellScript "nightlightd-seed-config" ''
    config_dir=${lib.escapeShellArg "${config.xdg.configHome}/nightlightd"}
    ${pkgs.coreutils}/bin/mkdir -p "$config_dir"
    if [ ! -e "$config_dir/config.toml" ]; then
      (set -C; printf 'gamma = 1.0\nnight_brightness = 1.0\n' > "$config_dir/config.toml")
    fi
    if [ ! -e "$config_dir/tray-icon" ]; then
      (set -C; printf 'night-badge\n' > "$config_dir/tray-icon")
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
        After = ["graphical-session-pre.target" "polybar.service"];
        Requires = ["polybar.service"];
        PartOf = ["graphical-session.target" "polybar.service"];
      };
      Service = {
        Type = "forking";
        ExecStart = "${pkgs.snixembed}/bin/snixembed --fork";
        Environment = [
          "GDK_BACKEND=x11"
          "XDG_CONFIG_HOME=${trayGtkConfig}"
        ];
        Restart = "on-failure";
        RestartSec = 3;
      };
      Install.WantedBy = ["graphical-session.target" "polybar.service"];
    };

    nightlight-tray = {
      Unit = {
        Description = "Nightlight tray controls";
        After = ["nightlightd.service" "snixembed.service"];
        Requires = ["snixembed.service"];
        PartOf = ["graphical-session.target" "snixembed.service"];
      };
      Service = {
        ExecStart = "${pkgs.nightlightd}/bin/nightlight-tray";
        Environment = ["PATH=${lib.makeBinPath [pkgs.nightlightd pkgs.systemd]}"];
        Restart = "on-failure";
        RestartSec = 3;
      };
      Install.WantedBy = ["graphical-session.target" "snixembed.service"];
    };
  };
}
