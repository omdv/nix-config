# Build them using 'nix build .#example'
{pkgs ? import <nixpkgs> {}, ...}: rec {
  openspec = pkgs.callPackage ./openspec {};
  feynman = pkgs.callPackage ./feynman {};
  oh-my-pi = pkgs.callPackage ./oh-my-pi {};
  nono = pkgs.callPackage ./nono {};
  strix = pkgs.callPackage ./strix {};
  nightlightd = pkgs.callPackage ./nightlightd {};
  security-event-alerts = pkgs.callPackage ./security-event-alerts {};
  condensed-metrics-font = pkgs.callPackage ./condensed-metrics-font {};
}
