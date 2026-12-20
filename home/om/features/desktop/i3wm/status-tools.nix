{
  pkgs,
  lib,
  config,
}: let
  # Primary NetworkManager-managed Wi-Fi, never the unmanaged USB adapter.
  wirelessInterface = "wlp170s0";
  battery = "BAT1";
  adapter = "ACAD";
  batteryDetails = pkgs.writeShellApplication {
    name = "polybar-battery-details";
    runtimeInputs = with pkgs; [coreutils gawk dunst];
    text = builtins.readFile ./polybar/battery-details.sh;
  };
  batteryAlerts = pkgs.writeShellApplication {
    name = "polybar-battery-alerts";
    runtimeInputs = with pkgs; [coreutils dunst];
    text = builtins.readFile ./polybar/battery-alerts.sh;
  };
  networkDetails = pkgs.writeShellApplication {
    name = "polybar-network-details";
    runtimeInputs = with pkgs; [coreutils networkmanager iw dunst];
    text = builtins.readFile ./polybar/network-details.sh;
  };
  wifiMenu = pkgs.writeShellApplication {
    name = "wifi-menu";
    runtimeInputs = with pkgs; [coreutils networkmanager dunst config.programs.rofi.package];
    text = builtins.readFile ./scripts/wifi-menu.sh;
  };
in {
  inherit wirelessInterface battery adapter batteryDetails networkDetails wifiMenu;
  batteryCommand = "${lib.getExe batteryDetails} ${lib.escapeShellArgs [battery adapter]}";
  batteryAlertCommand = "${lib.getExe batteryAlerts} ${lib.escapeShellArg battery}";
  networkCommand = "${lib.getExe networkDetails} ${lib.escapeShellArg wirelessInterface}";
  wifiMenuCommand = "${lib.getExe wifiMenu} ${lib.escapeShellArgs [wirelessInterface "${config.fontProfiles.monospace.family} 16"]}";
}
