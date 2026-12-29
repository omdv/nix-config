{
  lib,
  rustPlatform,
  systemd,
}:
rustPlatform.buildRustPackage {
  pname = "security-event-alerts";
  version = "0.1.0";
  src = lib.cleanSource ./.;
  cargoLock.lockFile = ./Cargo.lock;
  buildInputs = [systemd];
  meta = {
    description = "Event-driven audit and journal security alerts";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "security-event-alerts";
  };
}
