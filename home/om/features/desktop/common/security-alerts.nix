{pkgs, ...}: {
  systemd.user.services.security-event-desktop = {
    Unit = {
      Description = "Show security event desktop notifications";
      After = ["graphical-session-pre.target"];
      PartOf = ["graphical-session.target"];
    };
    Service = {
      ExecStart = "${pkgs.security-event-alerts}/bin/security-event-alerts desktop ${pkgs.libnotify}/bin/notify-send ${pkgs.coreutils}/bin/timeout";
      Restart = "on-failure";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
    };
    Install.WantedBy = ["graphical-session.target"];
  };
}
