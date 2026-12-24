{pkgs, ...}: {
  imports = [../../../../../modules/home-manager/fonts.nix];

  home.packages = [pkgs.condensed-metrics-font];

  fontProfiles = {
    enable = true;
    monospace = {
      family = "FiraCode Nerd Font Mono";
      package = pkgs.nerd-fonts.fira-code;
    };
    regular = {
      family = "Fira Sans";
      package = pkgs.fira-sans;
    };
    icons = {
      family = "Symbols Nerd Font";
      package = pkgs.nerd-fonts.symbols-only;
    };
  };
}
