{
  lib,
  rustPlatform,
  fetchFromGitHub,
  makeWrapper,
  pkg-config,
  libGL,
  libxkbcommon,
  libX11,
  libXcursor,
  libXi,
  libXrandr,
  libxcb,
  wayland,
  vulkan-loader,
}:
rustPlatform.buildRustPackage rec {
  pname = "nightlightd";
  version = "0.5.0";

  src = fetchFromGitHub {
    owner = "umutdinceryananer";
    repo = "nightlightd";
    rev = "v${version}";
    hash = "sha256-td3J0+PAz9E/zc3H5fVhAMBthLD+cXVq62MZkMh+VE0=";
  };

  cargoHash = "sha256-yf+f+Wu3O0dnV6SVB056WFkX3RmJAmKxHV+M7TzOrEI=";
  cargoBuildFlags = ["--workspace"];
  cargoTestFlags = ["--workspace"];

  nativeBuildInputs = [makeWrapper pkg-config];
  buildInputs = [libxkbcommon wayland];

  postInstall = ''
    # The tray finds the panel beside its own executable, including when PATH
    # does not contain the user's profile. Only the panel needs graphics libs.
    wrapProgram "$out/bin/nightlight-panel" \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [
      libGL
      libxkbcommon
      libX11
      libXcursor
      libXi
      libXrandr
      libxcb
      wayland
      vulkan-loader
    ]}
    install -Dm644 dist/nightlight-panel.desktop "$out/share/applications/nightlight-panel.desktop"
  '';

  meta = {
    description = "X11 screen colour temperature daemon and desktop controls";
    homepage = "https://github.com/umutdinceryananer/nightlightd";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
    mainProgram = "nightlightd";
  };
}
