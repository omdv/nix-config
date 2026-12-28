{
  pkgs,
  inputs,
  mkSecret,
  ...
}: {
  imports = [
    inputs.hardware.nixosModules.common-pc-ssd
    ./hardware-configuration.nix
    ./networking.nix
    ./tl-wn722n.nix

    ../common/global
    ../common/users/om

    ../common/optional/xserver.nix
    ../common/optional/i3wm.nix

    ../common/optional/alfa.nix
    ../common/optional/auditd.nix
    ../common/optional/containers.nix
    ../common/optional/java.nix
    ../common/optional/light.nix
    ../common/optional/ollama.nix
    ../common/optional/pipewire.nix
    ../common/optional/poweropts.nix
    ../common/optional/printers.nix
    ../common/optional/qemu.nix
    ../common/optional/quietboot.nix
    ../common/optional/steam.nix
    ../common/optional/vpn.nix

    # Monitoring
    ../common/monitoring/system-notifications.nix
    ../common/monitoring/smartd.nix
    ../common/monitoring/btrfs-scrub.nix
  ];

  boot = {
    kernelPackages = pkgs.linuxKernel.packages.linux_xanmod_latest;
    binfmt.emulatedSystems = [
      "aarch64-linux"
      "i686-linux"
    ];
    zswap.enable = true;
    kernel.sysctl."vm.swappiness" = 100;
  };

  # Low priority scheduling for Nix daemon (responsive system, slower builds)
  nix = {
    daemonCPUSchedPolicy = "idle";
    daemonIOSchedClass = "idle";
  };

  sops.secrets = {
    backup_passphrase = mkSecret {
      name = "backup_passphrase";
      sopsFile = ./secrets.yaml;
    };
    ntfy_system_topic = mkSecret {
      name = "ntfy_system_topic";
      sopsFile = ./secrets.yaml;
    };
  };

  hardware.graphics.enable = true;

  system.stateVersion = "23.05";
}
