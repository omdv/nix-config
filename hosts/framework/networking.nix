{
  lib,
  pkgs,
  ...
}: {
  networking = {
    hostName = "framework";
    useNetworkd = false;
    networkmanager = {
      enable = true;
      dns = "systemd-resolved";
      # Identity hygiene on Wi-Fi: no hostname in DHCP, no mDNS/LLMNR,
      # stable per-network random MAC (not hardware; no new DHCP client on
      # every reconnect). Hostname stays fixed (`framework`): rotating it
      # breaks X11 auth (`~/.Xauthority` is hostname-keyed).
      settings = {
        main."hostname-mode" = "none";
        connection = {
          "ipv4.dhcp-send-hostname" = false;
          "ipv6.dhcp-send-hostname" = false;
          "connection.mdns" = 0;
          "connection.llmnr" = 0;
          "wifi.cloned-mac-address" = "stable";
        };
        device."wifi.scan-rand-mac-address" = true;
      };
    };
    # SSH is opened only on tailscale0 (framework-only; homelab keeps LAN SSH).
    firewall.interfaces.tailscale0.allowedTCPPorts = [22];
  };

  services.openssh.openFirewall = false;

  # Framework-only: stop systemd-resolved from opening mDNS/LLMNR sockets at
  # all (shared hosts/common/global/resolved.nix keeps MulticastDNS=yes).
  services.resolved.settings.Resolve = {
    MulticastDNS = lib.mkForce "no";
    LLMNR = "no";
  };

  services.tailscale = {
    enable = true;
    package = pkgs.unstable.tailscale;
    port = 41414;
    openFirewall = true;
    extraSetFlags = [
      "--accept-dns=true"
      "--accept-routes=true"
    ];
  };

  systemd.services.tailscaled.serviceConfig = {
    Restart = "on-failure";
    RestartSec = "20s";
  };
}
