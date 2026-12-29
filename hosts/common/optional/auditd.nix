{
  config,
  lib,
  pkgs,
  ...
}: let
  notifier = "${pkgs.security-event-alerts}/bin/security-event-alerts";
  startNotifier = pkgs.writeShellScript "security-event-alerts-start" ''
    exec ${notifier} daemon "$(${pkgs.coreutils}/bin/id -u om)" ${pkgs.coreutils}/bin/timeout /etc/system-notify.sh
  '';
in {
  security.auditd.enable = true;
  security.auditd.plugins.security-events = {
    active = true;
    path = notifier;
    args = ["audit"];
    format = "string";
  };
  # auditd predates the plugin on a running machine; reconfigure it on
  # activation and whenever the plugin definition changes.
  systemd.services.auditd = {
    reloadIfChanged = true;
    restartTriggers = [config.environment.etc."audit/plugins.d/security-events.conf".source];
    serviceConfig.ExecReload = "${pkgs.audit}/bin/auditctl --signal reload";
  };
  security.audit = {
    enable = true;
    backlogLimit = 8192;
    rules = [
      # Directory watch remains active if authorized_keys is created or replaced.
      "-w /home/om/.ssh -p wa -k ssh_persistence"
      "-w /home/om/.config/systemd/user -p wa -k user_units"
      "-w /run/systemd/system -p wa -k runtime_units"
      "-w /etc/passwd -p wa -k account_change"
      "-w /etc/shadow -p wa -k account_change"
    ];
  };

  security.auditd.settings = {
    max_log_file = 32;
    num_logs = 5;
    max_log_file_action = "rotate";
  };

  # Home may be a separate filesystem. Load these rules only once it is mounted,
  # and create missing watch directories as their owner without altering existing modes.
  systemd.services.audit-rules-nixos = {
    wantedBy = lib.mkForce ["multi-user.target"];
    before = lib.mkForce ["shutdown.target"];
    after = ["local-fs.target"];
    unitConfig.RequiresMountsFor = "/home/om";
    preStart = ''
      umask 077
      ${pkgs.util-linux}/bin/runuser -u om -- ${pkgs.coreutils}/bin/mkdir -p \
        /home/om/.ssh /home/om/.config/systemd/user
    '';
  };

  systemd.services.security-event-alerts = {
    description = "Deliver security event alerts";
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      ExecStart = startNotifier;
      Restart = "on-failure";
      RuntimeDirectory = "security-event-alerts";
      RuntimeDirectoryMode = "0700";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = "read-only";
      ReadWritePaths = ["/run/security-event-alerts"];
      CapabilityBoundingSet = ["CAP_DAC_OVERRIDE" "CAP_DAC_READ_SEARCH"];
      RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6"];
    };
  };

  systemd.services.security-event-journal = {
    description = "Watch journal security events";
    wantedBy = ["multi-user.target"];
    after = ["security-event-alerts.service"];
    serviceConfig = {
      ExecStart = "${notifier} journal";
      Restart = "on-failure";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      CapabilityBoundingSet = "";
      RestrictAddressFamilies = ["AF_UNIX"];
    };
  };

  environment.systemPackages = [pkgs.audit];
}
