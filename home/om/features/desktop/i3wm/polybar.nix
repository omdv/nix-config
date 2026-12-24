{
  pkgs,
  config,
  lib,
  ...
}: let
  colors = config.colorscheme.palette;
  statusTools = import ./status-tools.nix {inherit pkgs lib config;};
  batteryAction = text: "%{A1:${statusTools.batteryCommand}:}${text}%{A}";
  networkActions = text: "%{A1:${statusTools.networkCommand}:}%{A3:${statusTools.wifiMenuCommand}:}${text}%{A}%{A}";
  mapStrings = f: xs: lib.map (x: f x) xs;
  commonDeps = with pkgs; [coreutils gnugrep];
  mkScriptFromFile = {
    name ? "script",
    deps ? [],
    scriptFile ? "",
    args ? [],
  }: let
    quotedArgs = lib.concatStringsSep " " (mapStrings (arg: "\"${arg}\"") args);
  in
    lib.getExe (pkgs.writeShellApplication {
      inherit name;
      text = builtins.readFile scriptFile; # or just text=cmd
      runtimeInputs = commonDeps ++ deps;
    })
    + " "
    + quotedArgs;
in {
  # service itself
  services.polybar = {
    enable = true;
    package =
      (pkgs.polybar.override {
        i3Support = true;
        alsaSupport = false;
        iwSupport = false;
        nlSupport = true;
        githubSupport = false;
      }).overrideAttrs (old: {
        patches =
          (old.patches or [])
          ++ [
            ./polybar/literal-ssid.patch
            ./polybar/tray-offset-y.patch
          ];
      });
    script = "polybar -q -r top &";
    config = {
      "bar/root" = {
        monitor = "eDP-1";
        override-redirect = true;
        wm-restack = "i3";
        height = "44px";
        radius = 0;
        bottom = false;

        background = colors.base00;
        foreground = colors.base05;
        border-size = "1px";
        border-color = colors.base00;
        padding-left = 0;
        padding-right = 3;
        module-margin-left = 0;
        module-margin-right = 0;

        font-0 = "Fira Sans Condensed:size=16;4";
        font-1 = "${config.fontProfiles.icons.family}:size=24;4";
        font-2 = "${config.fontProfiles.icons.family}:size=16;4";
        font-3 = "Condensed Metrics:size=16;4";
      };
      "bar/top" = {
        "inherit" = "bar/root";
        width = "100%";
        offset-y = 0;
        modules-left = "i3";
        modules-center = "date";
        modules-right = "email cpu mem temp systemd audio xkeyboard headscale wlan battery tray";
      };
      "module/tray" = {
        type = "internal/tray";
        tray-spacing = "8px";
        tray-padding = "2px";
        tray-offset-y = 2;
      };
      "module/date" = {
        type = "internal/date";
        interval = 60;
        date = "%Y-%m-%d";
        time = "%H:%M";
        label = "%date% %time%";
        label-font = 1;
      };
      "module/cpu" = {
        type = "internal/cpu";
        interval = 1;
        warn-percentage = 90;
        format = "<label>";
        format-padding = "2px";
        format-warn = "<label-warn>";
        format-warn-foreground = colors.base08;
        format-warn-padding = "2px";
        label-font = 1;
        label = "%{T4}%percentage:3%%{T-}% %{T3}%{T-}";
        label-warn = "%{T4}%percentage:3%%{T-}% %{T3}%{T-}";
      };
      "module/mem" = {
        type = "internal/memory";
        interval = 1;
        warn-percentage = 90;
        format = "<label>";
        format-padding = "2px";
        format-warn = "<label-warn>";
        format-warn-foreground = colors.base08;
        format-warn-padding = "2px";
        label-font = 1;
        label = "%{T4}%percentage_used:3%%{T-}% %{T3}%{T-}";
        label-warn = "%{T4}%percentage_used:3%%{T-}% %{T3}%{T-}";
      };
      "module/temp" = {
        type = "internal/temperature";
        interval = 1;
        thermal-zone = 4;
        units = false;
        warn-temperature = 70;
        format = "<label>";
        format-padding = "2px";
        format-warn = "<label-warn>";
        format-warn-foreground = colors.base08;
        format-warn-padding = "2px";
        label = "%{T4}%temperature-c:3%%{T-}°C %{T3}%{T-}";
        label-warn = "%{T4}%temperature-c:3%%{T-}°C %{T3}%{T-}";
      };
      "module/system" = {
        type = "custom/script";
        exec = mkScriptFromFile {
          deps = [pkgs.gawk];
          scriptFile = ./polybar/system-metrics.sh;
          args = [
            "${colors.base05}"
            "${colors.base02}"
            "${colors.base00}"
            "${colors.base0A}"
            "${colors.base00}"
            "${colors.base08}"
            "70"
            "90"
            "75"
            "90"
            "70"
            "85"
            "4"
          ];
        };
        interval = 1;
        format = "<label>";
        label = "%output%";
        label-font = 1;
      };
      "module/audio" = {
        type = "custom/script";
        tail = true;
        exec = mkScriptFromFile {
          deps = [pkgs.pulseaudio pkgs.wireplumber pkgs.gawk];
          scriptFile = ./polybar/volume-status.sh;
          args = [
            "alsa_output.pci-0000_00_1f.3.analog-stereo"
            "${colors.base05}"
            "${colors.base08}"
          ];
        };
        interval = "once";
        format-padding = "8px";
        label = "%output%";
        label-font = 1;
      };
      "module/wlan" = {
        type = "internal/network";
        interface = statusTools.wirelessInterface;
        interval = 5;
        ping-interval = 0;
        format-connected = networkActions "<ramp-signal> <label-connected>";
        format-connected-padding = "8px";
        format-disconnected = networkActions "<label-disconnected>";
        format-disconnected-padding = "8px";
        # The package patch prevents SSIDs from introducing formatting or actions.
        label-connected = "%essid:0:20:…%";
        label-connected-font = 1;
        label-disconnected = "%{T3}󰖪%{T-} Wi-Fi";
        label-disconnected-font = 1;
        label-disconnected-foreground = colors.base04;
        ramp-signal-font = 3;
        ramp-signal-0 = "󰤟";
        ramp-signal-0-foreground = colors.base0A;
        ramp-signal-1 = "󰤢";
        ramp-signal-1-foreground = colors.base0A;
        ramp-signal-2 = "󰤥";
        ramp-signal-3 = "󰤨";
      };
      "module/headscale" = {
        type = "custom/script";
        exec = mkScriptFromFile {
          deps = [pkgs.unstable.tailscale pkgs.jq];
          scriptFile = ./polybar/headscale-status.sh;
          args = [
            "${colors.base0B}"
            "${colors.base08}"
          ];
        };
        interval = 30;
        format = "<label>";
        format-padding = "8px";
        label = "%output%";
        label-font = 1;
      };
      "module/systemd" = {
        type = "custom/script";
        exec = mkScriptFromFile {
          deps = [pkgs.systemdMinimal];
          scriptFile = ./polybar/systemd-status.sh;
          args = [
            "${colors.base08}"
          ];
        };
        interval = 60;
        format = "<label>";
        format-padding = "8px";
        label = "%output%";
        label-font = 1;
      };
      "module/xkeyboard" = {
        type = "internal/xkeyboard";
        format = "<label-layout> <label-indicator>";
        format-padding = "5px";
        label-font = 1;
        label-layout-padding = "5px";
        label-layout-background = "${colors.base02}";
        label-layout-foreground = "${colors.base05}";
        label-indicator-background = "${colors.base02}";
        label-indicator-foreground = "${colors.base05}";
        label-indicator-padding = "5px";
      };
      "module/email" = {
        type = "custom/script";
        exec = mkScriptFromFile {
          deps = [pkgs.findutils pkgs.procps];
          scriptFile = ./polybar/email-status.sh;
          args = ["${colors.base05}"];
        };
        interval = 60;
        format = "<label>";
        format-padding = "8px";
        label = "%output%";
        label-font = 1;
      };
      "module/battery" = {
        type = "internal/battery";
        inherit (statusTools) battery adapter;
        full-at = 100;
        low-at = 19;
        poll-interval = 10;

        format-discharging = batteryAction "<ramp-capacity> <label-discharging>";
        format-discharging-padding = "8px";
        format-discharging-foreground = colors.base09;
        label-discharging = "%percentage_raw%%";
        label-discharging-foreground = colors.base09;

        format-charging = batteryAction "<ramp-capacity> <label-charging> <animation-charging>";
        format-charging-padding = "8px";
        format-charging-foreground = colors.base0B;
        label-charging = "%percentage_raw%%";
        label-charging-foreground = colors.base0B;
        animation-charging-0 = "󱐋";
        animation-charging-1 = "󱐋";
        animation-charging-font = 3;
        animation-charging-0-foreground = colors.base0B;
        animation-charging-1-foreground = colors.base03;
        animation-charging-framerate = 1000;

        # Native non-charging includes paused charging; do not claim "unplugged".
        format-full = batteryAction "<ramp-capacity> <label-full>";
        format-full-padding = "8px";
        label-full = "%percentage_raw%%";
        format-low = batteryAction "<ramp-capacity> <label-low>";
        format-low-padding = "8px";
        format-low-foreground = colors.base08;
        label-low = "%percentage_raw%%";
        label-low-foreground = colors.base08;

        # The low icon is red even when charging; other icons inherit the state color.
        ramp-capacity-font = 3;
        ramp-capacity-0 = "";
        ramp-capacity-0-foreground = colors.base08;
        ramp-capacity-1 = "";
        ramp-capacity-1-weight = 2;
        ramp-capacity-2 = "";
        ramp-capacity-2-weight = 4;
        ramp-capacity-3 = "";
        ramp-capacity-3-weight = 4;
        ramp-capacity-4 = "";
        ramp-capacity-4-weight = 4;
        ramp-capacity-5 = "";
        ramp-capacity-5-weight = 3;
        ramp-capacity-6 = "";
      };
      "module/i3" = {
        type = "internal/i3";
        format = "<label-state> <label-mode>";
        index-sort = true;
        wrapping-scroll = true;
        enable-click = true;
        pin-workspaces = true;
        fuzzy-match = true;

        ws-icon-0 = "1;󰎤";
        ws-icon-1 = "2;󰎧";
        ws-icon-2 = "3;󰎪";
        ws-icon-3 = "4;󰎭";
        ws-icon-4 = "5;󰎱";
        ws-icon-5 = "6;󰎳";
        ws-icon-6 = "7;󰎶";
        ws-icon-7 = "8;󰎹";
        ws-icon-8 = "9;󰎼";
        ws-icon-9 = "10;󰽽";

        format-background = colors.base00;

        label-mode = "%mode%";
        label-mode-font = 1;
        label-mode-padding = "10px";

        label-unfocused = "%icon%";
        label-unfocused-font = 2;
        label-unfocused-padding = "10px";

        label-focused = "%icon%";
        label-focused-font = 2;
        label-focused-padding = "10px";
        label-focused-foreground = colors.base06;
        label-focused-background = colors.base02;

        label-visible = "%icon%";
        label-visible-font = 2;
        label-visible-padding = "10px";

        label-urgent = "%index%";
        label-urgent-font = 1;
        label-urgent-padding = "10px";
      };
    };
  };
}
