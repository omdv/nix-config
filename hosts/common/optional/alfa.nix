{pkgs, ...}: {
  # Alfa MediaTek MT7612U USB Wi-Fi adapter.
  boot.kernelModules = ["mt76x2u"];

  hardware.enableRedistributableFirmware = true;

  environment.systemPackages = with pkgs; [
    aircrack-ng
    hcxdumptool
    hcxtools
    iw
    reaverwps
    usbutils
    wifite2
  ];
}
