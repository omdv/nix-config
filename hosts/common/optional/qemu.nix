{pkgs, ...}: {
  environment.systemPackages = with pkgs; [
    quickemu
    samba
  ];
  # samba for sharing files with the host; keep it off Wi-Fi/LAN interfaces
  services.samba = {
    enable = true;
    nmbd.enable = false;
    settings.global = {
      interfaces = "lo virbr0";
      "bind interfaces only" = "yes";
      "disable netbios" = "yes";
    };
  };
}
