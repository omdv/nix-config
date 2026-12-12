{pkgs, ...}: let
  pname = "AnotherRedisDesktopManager";
  version = "1.7.6";
  ardmAppImage = pkgs.fetchurl {
    url = "https://github.com/qishibo/AnotherRedisDesktopManager/releases/download/v${version}/Another-Redis-Desktop-Manager-linux-${version}-x86_64.AppImage";
    hash = "sha256-buUcPtFL+suxhDc8YdP2EwCIRBQmodAROpWvuHOOQ08=";
    name = "${pname}-${version}.AppImage";
  };
in {
  home.packages = with pkgs; [
    (writeShellScriptBin "AnotherRedisDesktopManager" ''
      #!${stdenv.shell}
      ${lib.getExe pkgs.appimage-run} ${ardmAppImage} "$@"
    '')
  ];

  xdg.desktopEntries."another-redis-desktop-manager" = {
    name = "Another Redis Desktop Manager";
    genericName = "Redis GUI Client";
    exec = "AnotherRedisDesktopManager";
    icon = "redis";
    categories = ["Development" "Utility"];
    comment = "A faster, better and more stable redis desktop manager.";
  };
}
