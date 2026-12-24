{
  runCommand,
  python3,
  fira-sans,
  fetchurl,
}:
runCommand "condensed-metrics-font" {
  nativeBuildInputs = [(python3.withPackages (ps: [ps.fonttools]))];
} ''
  mkdir -p "$out/share/fonts/opentype" "$out/share/licenses/condensed-metrics"
  python ${./condensed-metrics-font.py} \
    ${fira-sans}/share/fonts/opentype/FiraSansCondensed-Regular.otf \
    "$out/share/fonts/opentype/CondensedMetrics-Regular.otf"
  cp ${fetchurl {
    url = "https://raw.githubusercontent.com/google/fonts/ba5b6e57f9ba58c967fbe54dafb5eaa12fcc77c9/ofl/firasans/OFL.txt";
    hash = "sha256-jySELpF0vtoYpVbCrn1U9dxEQ0DBmjqe934jvKNmrb0=";
  }} "$out/share/licenses/condensed-metrics/OFL.txt"
''
