{pkgs, ...}: {
  security.auditd.enable = true;
  security.audit = {
    enable = true;
    backlogLimit = 8192;
    rules = [
      # Executions by the primary user without elevated privileges
      "-a always,exit -F arch=b64 -S execve -F uid=1001 -F euid!=0 -k user_exec"
      # Elevated executions from om's login session (sudo and its children)
      "-a always,exit -F arch=b64 -S execve -F euid=0 -F auid=1001 -k priv_exec"
      # Persistence via user and runtime systemd units. /etc/systemd/system is
      # a read-only NixOS symlink replaced on every rebuild, so it cannot be watched.
      "-w /home/om/.config/systemd/user -p wa -k user_units"
      "-w /run/systemd/system -p wa -k runtime_units"
    ];
  };

  security.auditd.settings = {
    max_log_file = 32;
    num_logs = 5;
    max_log_file_action = "rotate";
  };

  environment.systemPackages = [pkgs.audit];
}
