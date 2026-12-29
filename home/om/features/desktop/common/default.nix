{pkgs, ...}: {
  imports = [
    ./brave.nix
    ./cursor.nix
    ./easyeffects.nix
    ./fonts.nix
    ./firefox.nix
    ./gtk.nix
    ./keyring.nix
    ./kitty.nix
    ./qutebrowser.nix
    ./security-alerts.nix
    ./terminal-desktop-entries.nix
    ./zellij-helpers.nix
    ./pavucontrol.nix
    ./xdg.nix
  ];

  home.packages = [
    pkgs.appimage-run
    pkgs.feh
    pkgs.maim
    pkgs.qgis
    pkgs.simplescreenrecorder
    pkgs.steam-run
  ];

  services.gpg-agent.pinentry.package = pkgs.pinentry-rofi;
}
