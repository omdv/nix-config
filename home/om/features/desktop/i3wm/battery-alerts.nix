{
  pkgs,
  lib,
  config,
  ...
}: let
  statusTools = import ./status-tools.nix {inherit pkgs lib config;};
in {
  systemd.user.services.polybar-battery-alerts = {
    Unit = {
      Description = "Check for low battery charge";
      After = ["graphical-session-pre.target"];
      PartOf = ["graphical-session.target"];
    };
    Service = {
      Type = "oneshot";
      ExecStart = statusTools.batteryAlertCommand;
      TimeoutStartSec = "5s";
    };
  };

  systemd.user.timers.polybar-battery-alerts = {
    Unit = {
      Description = "Check battery warnings during the graphical session";
      After = ["graphical-session-pre.target"];
      PartOf = ["graphical-session.target"];
    };
    Timer = {
      OnActiveSec = "5s";
      OnUnitInactiveSec = "60s";
      AccuracySec = "5s";
      Persistent = false;
    };
    Install.WantedBy = ["graphical-session.target"];
  };
}
