# Repository Guidelines

## Project Overview

Personal NixOS + home-manager configuration managed as a Nix flake. Targets two machines: `framework` (laptop, i3wm desktop) and `homelab` (headless server). All system and user configuration is declarative; secrets are encrypted with sops-nix/age and committed to the repo.

---

## Architecture & Data Flow

```text
flake.nix
├── inputs          — nixpkgs 25.11, nixpkgs-unstable, home-manager, sops-nix,
│                     nixos-hardware, nix-colors, nixvim, firefox-addons
├── overlays/       — three overlays applied to pkgs: flake-inputs, unstable, additions
├── lib/
│   ├── mkHost.nix  — wraps lib.nixosSystem; loads hosts/<name>/
│   ├── mkHome.nix  — wraps lib.homeManagerConfiguration; passes declared host identity and local flake path
│   └── mkSecret.nix— produces a sops.secrets entry (owner=om, mode=0400, /run/user-secrets/<name>)
├── hosts/          — NixOS system configs
├── home/           — home-manager user configs
├── modules/        — custom NixOS modules exported; custom HM modules loaded by owning scopes
└── pkgs/           — custom package derivations exposed as flake packages
```

**Overlay precedence** (applied in order): `flake-inputs` → `unstable` → `additions` → `modifications` (empty). The `unstable` overlay exposes `pkgs.unstable.*`; the `additions` overlay exposes custom packages from `pkgs/` directly as `pkgs.<name>`.

**home-manager** is used standalone (not as a NixOS module). `mkHome` hard-codes `x86_64-linux`; per-user `nixpkgs.nix` applies all flake overlays.

### Visual Architecture

```mermaid
graph TB
    %% Entry point
    flake[flake.nix<br/>Entry Point]

    %% Inputs
    inputs[Flake Inputs<br/>nixpkgs, home-manager,<br/>sops-nix, nix-colors, etc.]

    %% Lib functions
    lib[lib/<br/>Helper Functions]
    mkHost[mkHost.nix]
    mkHome[mkHome.nix]
    mkSecret[mkSecret.nix]

    %% Overlays
    overlays[overlays/<br/>Package Overlays]
    overlay1[flake-inputs]
    overlay2[unstable]
    overlay3[additions]

    %% Custom packages
    pkgs[pkgs/<br/>Custom Packages]
    pkg1[oh-my-pi]
    pkg2[pi-coding-agent]
    pkg3[rustledger]

    %% NixOS configs
    hosts[NixOS Configurations]
    framework[hosts/framework/<br/>Laptop Config]
    homelab[hosts/homelab/<br/>Server Config]
    common[hosts/common/]
    global[common/global/<br/>Applied to ALL hosts]
    optional[common/optional/<br/>Opt-in features]

    %% Home-manager configs
    home[Home Manager Configurations]
    hm_framework[home/om/framework.nix<br/>Laptop User Config]
    hm_homelab[home/om/homelab.nix<br/>Server User Config]
    hm_global[home/om/global/<br/>Universal config]
    portable[features/cli + development<br/>Portable terminal tools]
    graphical[features/desktop + development/graphical<br/>Graphical applications]
    %% Custom modules
    modules[Custom Modules]
    nixos_mod[modules/nixos/<br/>smartd]
    hm_mod[modules/home-manager/<br/>fonts, i3scaling]

    %% Connections - Entry
    flake --> inputs
    flake --> lib
    flake --> overlays
    flake --> modules
    flake --> hosts
    flake --> home

    %% Lib connections
    lib --> mkHost
    lib --> mkHome
    lib --> mkSecret

    %% Overlay connections
    overlays --> overlay1
    overlays --> overlay2
    overlays --> overlay3
    overlay3 --> pkgs
    pkgs --> pkg1
    pkgs --> pkg2
    pkgs --> pkg3

    %% NixOS connections
    mkHost -.creates.-> framework
    mkHost -.creates.-> homelab
    hosts --> framework
    hosts --> homelab
    hosts --> common
    common --> global
    common --> optional
    framework --> global
    framework --> optional
    homelab --> global
    homelab --> optional

    %% Home-manager connections
    mkHome -.creates.-> hm_framework
    mkHome -.creates.-> hm_homelab
    home --> hm_framework
    home --> hm_homelab
    hm_framework --> hm_global
    hm_framework --> portable
    hm_framework --> graphical
    hm_homelab --> hm_global
    hm_homelab --> portable

    %% Module connections
    modules --> nixos_mod
    modules --> hm_mod
    framework -.uses.-> nixos_mod
    homelab -.uses.-> nixos_mod
    mkHome -.loads i3scaling.-> hm_mod
    graphical -.loads fonts.-> hm_mod

    %% Overlay application
    overlays -.applied to.-> framework
    overlays -.applied to.-> homelab
    overlays -.applied to.-> hm_framework
    overlays -.applied to.-> hm_homelab

    %% Styling
    classDef entryPoint fill:#82AAFF,stroke:#333,stroke-width:3px,color:#000
    classDef factory fill:#C3E88D,stroke:#333,stroke-width:2px,color:#000
    classDef config fill:#FFCB6B,stroke:#333,stroke-width:2px,color:#000
    classDef resource fill:#F07178,stroke:#333,stroke-width:2px,color:#000

    class flake entryPoint
    class mkHost,mkHome,mkSecret factory
    class framework,homelab,hm_framework,hm_homelab config
    class overlays,pkgs,modules,portable,graphical resource
```

---

## Key Directories

| Path | Purpose |
|---|---|
| `flake.nix` | Entry point; all inputs, factory wiring, outputs |
| `lib/` | `mkHost`, `mkHome`, `mkSecret` factory functions |
| `hosts/<name>/` | NixOS system config per machine (hardware, boot, sops, optional modules) |
| `hosts/common/global/` | NixOS modules applied to every host (locale, nix, openssh, sops, fish, nix-ld, nix-index) |
| `hosts/common/optional/` | Optional NixOS modules selected per host (i3wm, pipewire, k3s, libvirt, steam, etc.) |
| `home/om/` | Home-manager config for user `om`; host entry points select role-appropriate feature bundles |
| `home/om/global/` | Universal HM identity, lifecycle, and Nix configuration; always imported |
| `home/om/backup/` | Shared Borgmatic policy plus explicit framework and homelab repository, source, and schedule inputs |
| `home/om/features/cli/` | Portable shell, terminal, editor, and command-line tooling imported by both hosts |
| `home/om/features/development/` | Portable development and operations tooling imported by both hosts |
| `home/om/features/desktop/` | Framework-only desktop applications, fonts, Kitty, graphical utilities, and launchers |
| `home/om/features/development/graphical/` | Framework-only graphical editors and development applications |
| `modules/nixos/` | Custom NixOS modules (`smartd.nix`) exported as `nixosModules` |
| `modules/home-manager/` | Custom HM modules: `i3scaling` loaded by `mkHome`, `fonts` loaded by the desktop font feature |
| `overlays/` | Nixpkgs overlay definitions |
| `pkgs/` | Custom package derivations (`oh-my-pi`, `pi-coding-agent`, `rustledger`) |
| `scripts/` | Ad-hoc shell scripts (k3s management, homelab ops) |

---

## Development Commands

```bash
# Enter dev shell (provides git, pre-commit, detect-secrets)
nix develop

# Rebuild NixOS system (run on the target machine)
sudo nixos-rebuild switch --flake .#framework
sudo nixos-rebuild switch --flake .#homelab

# Apply home-manager config (standalone, run as user)
home-manager switch --flake .#om@framework
home-manager switch --flake .#om@homelab

# Build a custom package
nix build .#oh-my-pi
nix build .#rustledger
nix build .#pi-coding-agent

# Format Nix files (alejandra)
nix fmt

# Update all flake inputs
nix flake update

# Update a single input
nix flake update nixpkgs

# Encrypt/edit a secrets file
sops home/om/secrets.yaml
sops hosts/framework/secrets.yaml
```

---

## Code Conventions & Common Patterns

### Module structure

Every feature module is a function `{ pkgs, config, lib, inputs, outputs, ... }: { ... }`. The `imports` list composes sub-modules; `home.packages` adds packages; program-specific config uses `programs.<name>.*`.

```nix
# Typical feature module
{ pkgs, ... }: {
  imports = [ ./sub-feature.nix ];
  home.packages = [ pkgs.some-tool pkgs.unstable.other-tool ];
  programs.some-tool = {
    enable = true;
    settings = { ... };
  };
}
```

### Home Manager host roles

Home Manager modules are grouped by runtime role:

- `global` MUST remain safe for every host and contain only universal identity, lifecycle, Nix, and shared module configuration.
- `features/cli` and `features/development` MUST remain usable on the headless `homelab` profile. Terminal and TUI applications, including terminal pinentry, belong here.
- `features/desktop` owns graphical applications, fonts, Kitty, graphical pinentry, XDG desktop entries, and helpers that require a graphical terminal.
- `features/development/graphical` owns graphical editors and development applications.

`home/om/homelab.nix` imports only universal and portable roles. `home/om/framework.nix` imports those roles plus desktop and graphical development roles.

### Stable vs. unstable packages

- Stable nixpkgs: `pkgs.<name>` (nixos-25.11)
- Unstable nixpkgs: `pkgs.unstable.<name>` (nixos-unstable via overlay)
- Custom packages: `pkgs.<name>` (via `additions` overlay from `pkgs/`)

### Custom package patterns

Three patterns in use:

1. **Prebuilt binary + patchelf** (`oh-my-pi`): `stdenv.mkDerivation` with `fetchurl`, `dontUnpack = true`, manual `patchelf --set-interpreter` for self-contained binaries (e.g., Bun-compiled). Do NOT use `autoPatchelfHook` for self-contained binaries.

2. **Prebuilt binary + autoPatchelfHook** (`strix`): `stdenv.mkDerivation` with `fetchurl` + `autoPatchelfHook` for binaries that do need library resolution.

3. **Shell wrapper** (`pi-coding-agent`): `writeShellScriptBin` that patches `$PATH` and delegates to an external tool.

```nix
# Pattern 1 — self-contained binary
{ stdenv, fetchurl, lib, patchelf }:
stdenv.mkDerivation {
  dontUnpack = true; dontBuild = true; dontPatchELF = true; dontStrip = true;
  installPhase = ''
    install -D -m755 $src $out/bin/omp
    patchelf --set-interpreter "$(cat $NIX_CC/nix-support/dynamic-linker)" $out/bin/omp
  '';
}

# Pattern 3 — shell wrapper
{ writeShellScriptBin, nodejs_22 }:
writeShellScriptBin "pi" ''
  export PATH="${nodejs_22}/bin:$PATH"
  exec npx @mariozechner/pi-coding-agent "$@"
''
```

### Secrets

- Encrypted with `sops` (age keys), committed as `secrets.yaml` blobs.
- Three secrets files: `hosts/framework/secrets.yaml`, `hosts/homelab/secrets.yaml`, `home/om/secrets.yaml`.
- Each encrypted with the host's age key AND the user `om` age key (see `.sops.yaml`).
- In NixOS configs: reference via `sops.secrets.<name>` with `defaultSopsFile` set.
- In home-manager: `sops.defaultSopsFile = ./secrets.yaml; sops.secrets.<name> = {};`.
- `mkSecret` helper sets `owner=om`, `group=wheel`, `mode=0400`, path at `/run/user-secrets/<name>` (underscores replaced with hyphens).

### Theming

`nix-colors` is injected as `colors` via `extraSpecialArgs` in `mkHome`. Host configs set `colorscheme = colors.colorSchemes.<scheme-name>`. Current scheme: `catppuccin-mocha` on framework, `solarized-dark` on homelab.

### Adding a new custom package

1. Create `pkgs/<name>/default.nix`.
2. Add `<name> = pkgs.callPackage ./<name> { };` to `pkgs/default.nix`.
3. Reference in home-manager as `pkgs.<name>` (available via `additions` overlay).
4. Optionally add to `home/om/features/<feature>/default.nix` under `home.packages`.

### Adding a new host feature (optional NixOS module)

1. Create `hosts/common/optional/<name>.nix`.
2. Import it explicitly in `hosts/<hostname>/default.nix`.

---

## Important Files

| File | Role |
|---|---|
| `flake.nix` | Root: all inputs, overlays wiring, `mkHost`/`mkHome` calls, package outputs |
| `lib/mkHost.nix` | NixOS system factory |
| `lib/mkHome.nix` | home-manager config factory; injects host identity, local flake path, sops-nix, nix-colors, and shared HM modules |
| `lib/mkSecret.nix` | sops secret entry factory |
| `overlays/default.nix` | Defines `unstable`, `additions`, `flake-inputs` overlays |
| `pkgs/default.nix` | Custom package index (callPackage per entry) |
| `home/om/nixpkgs.nix` | Applies all flake overlays in standalone HM; enables `allowUnfree` |
| `home/om/framework.nix` | Framework laptop home-manager entry; imports all feature groups |
| `home/om/homelab.nix` | Homelab home-manager entry; imports minimal feature set |
| `hosts/framework/default.nix` | Framework NixOS system config (hardware, boot, kernel, sops) |
| `hosts/homelab/default.nix` | Homelab NixOS system config |
| `hosts/common/global/` | NixOS modules applied universally |
| `.sops.yaml` | SOPS creation rules mapping secrets files to age recipients |
| `shell.nix` | Dev shell with `pre-commit` and `detect-secrets` |

---

## Runtime & Tooling

- **Nix**: flakes enabled; requires `nix-command` and `flakes` experimental features.
- **Formatter**: `alejandra` (`nix fmt` at root).
- **Secrets**: `sops` CLI with age keys. Key locations: `~/.config/sops/age/keys.txt` (user), host keys in `/etc/ssh/` via sops-nix.
- **Dev shell**: `nix develop` provides `git`, `pre-commit`, `detect-secrets`.
- **No Makefile** or justfile. All operations are bare `nix` or `nixos-rebuild` / `home-manager` commands.
- **nixpkgs channel**: stable `nixos-25.11`; unstable via separate input.
- **home-manager channel**: `release-25.11` tracking stable nixpkgs.

### Strix on rootless Podman

- Strix is framework-only: `home/om/features/optional/strix.nix` installs a wrapper around `pkgs.strix` and declares the rootless `podman.socket` user unit. Homelab MUST remain unchanged.
- The wrapper preserves an explicit `DOCKER_HOST`; otherwise it uses `unix://${XDG_RUNTIME_DIR}/podman/podman.sock`. Keep `virtualisation.podman.enable` and `dockerCompat` enabled and `virtualisation.docker.enable` disabled.
- This is an experimental compatibility path, not upstream-supported Podman integration. Native support is still proposed in [usestrix/strix#1284](https://github.com/usestrix/strix/pull/1284).
- Locally verified with Podman 5.8.9, Docker SDK 7.1.0, and API 1.44: ping/version negotiation, image pull, container creation, bind mounts, `NET_ADMIN`/`NET_RAW`, `host.docker.internal=host-gateway`, start, exec, inspect, and delete all succeeded.
- The user socket grants broad control over that user's containers. Keep it on the local Unix socket; NEVER expose it over TCP.
- Interactive Fish `strix` invocations set `STRIX_LLM=openrouter/z-ai/glm-5.3` and retrieve `LLM_API_KEY` from `pass show llm/openrouter/general-key` with function-local exports. Credential retrieval failure stops before Strix launches; non-Fish callers must supply their own provider environment.
- First local scan downloads Strix's sandbox image. NEVER use global Strix provider exports, place credentials in Nix, or commit them.
- Run Strix only against targets you are authorized to assess. Verification MUST NOT launch a penetration test or consume model credits.
- Update through Nix, not `strix --update`: change the version, URL, and hash in `pkgs/strix/default.nix`, then run `nix build .#strix` and re-run the Podman compatibility probe.

### Network identity privacy on framework

- Framework-only network privacy lives in `hosts/framework/networking.nix`; homelab is unchanged (it stays on one network).
  - NetworkManager defaults: `main.hostname-mode=none`, `ipv4/ipv6.dhcp-send-hostname=false`, `connection.mdns=0`, `connection.llmnr=0`, `wifi.cloned-mac-address=stable`, `device.wifi.scan-rand-mac-address=true`. `connection.mdns=0`/`llmnr=0` make resolved disable mDNS/LLMNR on the Wi-Fi link (`resolvectl status wlp170s0` shows `-mDNS -LLMNR`); `hosts/framework/networking.nix` also sets framework-only `services.resolved.settings.Resolve.{MulticastDNS,LLMNR}="no"` so resolved opens no 5353/5355 sockets on framework at all. Shared `hosts/common/global/resolved.nix` and homelab stay untouched (`MulticastDNS=yes`).
  - `wifi.cloned-mac-address=stable` derives a random-looking MAC per connection profile/SSID from `machine-id` + profile UUID: different across networks, not the hardware MAC, and the same across reconnects so DHCP keeps one lease. `random` (new MAC per activation) was tested and caused a duplicate-IP DHCP conflict on `Barcelo`; `permanent`/`preserve` expose the Intel MAC.
  - The system hostname is never rotated. Rotating the kernel hostname broke X11 auth (`~/.Xauthority` is keyed by `framework/unix:0`), polybar's i3 module, and new terminals; it also adds no network privacy once DHCP/mDNS/LLMNR/NetBIOS are suppressed.
  - The static hostname (`framework.x9.rs`, `/etc/hostname`) and Tailscale identity are never changed.
  - Per-profile overrides are manual: `nmcli connection modify <name> 802-11-wireless.cloned-mac-address random` (fresh per activation), `permanent` (hardware MAC), or `stable-ssid`.
- DNS-over-TLS / global `resolved.nix` changes were dropped: opportunistic DoT degraded to plaintext on `Barcelo` (TCP 853 blocked) and the global resolver change also affected homelab, which doesn't need it.
- SSH: framework sets `services.openssh.openFirewall = false` in `hosts/framework/networking.nix` and accepts TCP 22 only on `tailscale0`; homelab keeps the default `openFirewall = true` LAN SSH. Use `ssh framework` over Tailscale; there is no LAN SSH on framework.
- Samba (`hosts/common/optional/qemu.nix`, framework-only): `nmbd` disabled, `disable netbios=yes`, `smbd` bound to `lo virbr0`; no NetBIOS announcements and no SMB listener on Wi-Fi/LAN. Homelab Samba shares (`hosts/common/optional/samba.nix`) are unchanged.
- Verify after activation: `resolvectl status` (framework global and `wlp170s0` both `-mDNS -LLMNR`), no resolved 5353/5355 sockets (only Brave's 5353), `hostname` stays `framework`, `ip link show wlp170s0` (MAC differs from permanent), `nmcli -g ipv4.dhcp-send-hostname con show <active>` (false), `systemctl is-active samba-nmbd` (inactive), `ss -tulpn | grep ':445'` (only `lo`/`virbr0`), and inbound TCP 22 blocked on Wi-Fi but reachable over Tailscale.

### Key tools configured in this repo

| Tool | Config location |
|---|---|
| fish (primary shell) | `home/om/features/cli/fish.nix` |
| neovim (nixvim) | `home/om/features/nixvim/` |
| Lem (terminal editor) | `home/om/features/cli/default.nix` |
| Strix (experimental Podman compatibility) | `home/om/features/optional/strix.nix`, `pkgs/strix/default.nix` |
| kitty (primary terminal) | `home/om/global/kitty.nix` |
| tmux | `home/om/features/cli/tmux.nix` |
| starship | `home/om/features/cli/starship.nix` |
| i3wm | `home/om/features/desktop/i3wm/` |
| k9s | `home/om/features/productivity/k9s.nix` |

---

## Testing & QA

There is no automated test suite. Validation is by building and activating:

```bash
# Dry-run NixOS rebuild (checks evaluation + build without activating)
sudo nixos-rebuild dry-activate --flake .#framework

# Build without activating (catches build failures)
nixos-rebuild build --flake .#framework

# Check flake evaluation (fast, no build)
nix flake check

# Build a specific package to verify it
nix build .#oh-my-pi
```

Pre-commit hooks are available (`pre-commit` in dev shell); `detect-secrets` is configured to prevent accidental secret commits. Encrypted `secrets.yaml` files are the correct pattern — never commit plaintext secrets.
