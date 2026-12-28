# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: {
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
    ../../modules/services/zsa-udev.nix
    inputs.home-manager.nixosModules.default
    # Config kept out of this public repo (see flake.nix).
    inputs.nixos-private.nixosModules.precision
    ../../modules/services/fingerprint.nix
    ../../modules/services/printing.nix
    ../../modules/services/audiobox-defaults.nix
    ../../modules/services/postgresql.nix
    ../../modules/system/baseline.nix
    ../../modules/programs/hyprland/portal.nix
    ../../modules/system/secret-service.nix
  ];

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "precision"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = true;
  # Wi-Fi uses a made-up MAC address per network name (SSID), the same one on
  # every visit, which makes the laptop harder to recognise across networks. A
  # network that binds something to the real address (a router reservation, an
  # office allowlist) sees a new device once; to exempt one network:
  #   nmcli connection modify "<name>" 802-11-wireless.cloned-mac-address permanent
  networking.networkmanager.wifi.macAddress = "stable-ssid";
  # systemd-resolved gives Tailscale per-link split DNS: only *.ts.net goes to
  # MagicDNS (100.100.100.100); everything else uses the DHCP resolver directly.
  # Without it tailscaled becomes the sole resolver in resolv.conf and all DNS
  # dies whenever it loses its upstream (link flap, resume, tailnet hiccup).
  services.resolved.enable = true;
  # LLMNR answers name queries from anyone on the LAN; nothing here uses it.
  services.resolved.settings.Resolve.LLMNR = false;
  networking.networkmanager.dns = "systemd-resolved";

  # Set your time zone.
  time.timeZone = "America/Sao_Paulo";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "pt_BR.UTF-8";
    LC_IDENTIFICATION = "pt_BR.UTF-8";
    LC_MEASUREMENT = "pt_BR.UTF-8";
    LC_MONETARY = "pt_BR.UTF-8";
    LC_NAME = "pt_BR.UTF-8";
    LC_NUMERIC = "pt_BR.UTF-8";
    LC_PAPER = "pt_BR.UTF-8";
    LC_TELEPHONE = "pt_BR.UTF-8";
    LC_TIME = "pt_BR.UTF-8";
  };

  # Configure keymap in X11
  # services.xserver = {
  #   xkb.layout = "br";
  #   xkb.variant = "";
  # };

  security.rtkit.enable = true;
  services.pipewire = let
    # PipeWire 1.6.9's bluez5 plugin could leave a headset's voice link (the SCO
    # transport) in an error state when the headset went back to music mode while
    # audio was still playing into it. The next switch to headset mode handed that
    # error to the new nodes, which never recovered: in a call, the AirPods' mic
    # went silent and the call audio died (pipewire#5467, #5542, #5476). 1.6.11 has
    # both upstream fixes, d80b8060 (pipewire!2997) and b7246d0d (pipewire!3004),
    # as their 1.6 backports 335e4662 and 5412be36; they were patched into 1.6.9
    # here until nixpkgs took 1.6.11. The plugin runs inside WirePlumber, which
    # loads it from the libpipewire it was built against, so WirePlumber is built
    # against this PipeWire too (nixpkgs' own build, while nothing patches it
    # here). The script below also relies on this PipeWire's bluez5 Route and
    # Props behaviour and on its param cache. Those files are unchanged in
    # 1.6.12; any other version fails evaluation until someone checks all of that.
    pipewire =
      if builtins.elem pkgs.pipewire.version ["1.6.11" "1.6.12"]
      then pkgs.pipewire
      else throw "pipewire ${pkgs.pipewire.version}: check that it has upstream d80b8060 and b7246d0d (pipewire!2997, !3004; on the 1.6 branch 335e4662 and 5412be36), re-applying them as patches if not; check hosts/precision/wireplumber/bluez-loopback-mute.lua against its bluez5 Route and Props behaviour and its param cache (src/pipewire/impl-device.c, impl-node.c), and update README's AirPods section; then update the version in hosts/precision/configuration.nix";
    wireplumber = pkgs.wireplumber.override {inherit pipewire;};
    # WirePlumber's Bluetooth input can keep a mute where no tool shows it, and a
    # profile switch can drop a mute set just before it; wireplumber/
    # bluez-loopback-mute.lua keeps the mute where every tool looks. It hooks into
    # WirePlumber's route restore (checked against 0.5.18 through 0.5.21) and relies
    # on the bluez5 Route behaviour of the PipeWire pinned above, so any other
    # WirePlumber version fails evaluation until someone checks the script
    # against it. The build checks the script with WirePlumber's Lua (5.5) and
    # the fragment with PipeWire's SPA JSON parser.
    bluezLoopbackMute =
      if builtins.elem wireplumber.version ["0.5.18" "0.5.19" "0.5.20" "0.5.21"]
      then
        pkgs.runCommand "wireplumber-bluez-loopback-mute" {
          nativeBuildInputs = [pkgs.lua5_5 pipewire];
        } ''
          luac -p ${./wireplumber/bluez-loopback-mute.lua}
          spa-json-dump ${./wireplumber/90-bluez-loopback-mute.conf} >/dev/null
          install -Dm444 ${./wireplumber/bluez-loopback-mute.lua} \
            $out/share/wireplumber/scripts/bluez-loopback-mute.lua
          install -Dm444 ${./wireplumber/90-bluez-loopback-mute.conf} \
            $out/share/wireplumber/wireplumber.conf.d/90-bluez-loopback-mute.conf
        ''
      else throw "wireplumber ${wireplumber.version}: check hosts/precision/wireplumber/bluez-loopback-mute.lua against it (route-restore hooks, select-routes data), then update the version in hosts/precision/configuration.nix";
  in {
    enable = true;
    package = pipewire;
    wireplumber.package = wireplumber;
    wireplumber.configPackages = [bluezLoopbackMute];
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # Configure console keymap
  console.keyMap = "br-abnt2";

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.nic = {
    isNormalUser = true;
    description = "nicolas";
    # Not docker (rootful Docker is off here, and its socket would be root without
    # a password). input/uinput stay: talkd and the foot pedal read and inject
    # keys as nic.
    extraGroups = ["networkmanager" "wheel" "uinput" "dialout"];
    packages = with pkgs; [];
  };

  # home man
  home-manager = {
    extraSpecialArgs = {inherit inputs;};
    users = {
      "nic" = import ./home.nix;
    };
    backupFileExtension = "backup";
  };

  ## don't need docker for now
  # virtualisation.docker.enable = true;
  virtualisation.podman.enable = true;

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    bat
    dust
    firefox
    fzf
    grim
    htop
    keepassxc
    keymapp
    mako
    networkmanagerapplet
    pavucontrol
    playerctl
    procs
    ripgrep
    # rofi-wayland
    slack
    slurp
    sxiv
    tailscale
    tree-sitter
    vscode-extensions.vadimcn.vscode-lldb
    wl-clipboard
    xdg-utils
    xournalpp
    zathura
    # The tested build pinned in flake.nix, until nixos-unstable has it.
    inputs.nixpkgs-ladybird.legacyPackages.${pkgs.stdenv.hostPlatform.system}.ladybird
  ];

  # Flakes
  nix.settings.experimental-features = ["nix-command" "flakes"];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  #   settings = {
  #     default-cache-ttl = 600;
  #   };
  # };

  # List services that you want to enable:

  # SSH from desktop, and only from desktop: the mirror of desktop's sshd. Three
  # gates, all required. The firewall rules nixos-private adds accept port 22 on
  # tailscale0 from desktop's tailnet addresses and drop it from everywhere else;
  # sshd's AllowUsers (also nixos-private) admits nic from those addresses alone;
  # and login takes desktop's key AND nic's account password. The key is
  # desktop's ~/.ssh/id_ed25519.pub, also used to sign commits: GitHub's signing
  # key "nixos-desktop", SHA256:IZenfG+5O7P181YXNgh4sUcfkvf64IsjKPDvsS3zQSg.
  services.openssh = {
    enable = true;
    # The module's default (true) adds 22 to the global allowed ports, ahead of
    # the firewall rules that restrict it.
    openFirewall = false;
    # Keys only from users.users.nic below, never from ~/.ssh/authorized_keys.
    authorizedKeysInHomedir = false;
    settings = {
      # Comma-separated methods are both required, not alternatives.
      AuthenticationMethods = "publickey,password";
      PasswordAuthentication = true;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };
  # nixos-private sets AllowUsers; without it, sshd here would take desktop's key
  # from every tailnet peer, and evaluation would not notice. So it refuses.
  assertions = [
    {
      assertion = config.services.openssh.settings.AllowUsers != null;
      message = "precision: services.openssh.settings.AllowUsers is unset. nixos-private sets it to desktop's tailnet addresses; without it sshd accepts desktop's key from every tailnet peer.";
    }
  ];
  users.users.nic.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILy3ExAodweUAWq3torW2iss4A7EXOiZ8GkjjXSGKWhp nic@desktop"
  ];

  services.tailscale = {
    enable = true;
    # UDP 41641, Tailscale's own transport; nothing else of it is opened here.
    openFirewall = true;
    # Tailscale's own SSH server would answer port 22 on the tailnet itself, past
    # sshd and all three gates. It is a persisted setting, so state it here.
    extraSetFlags = ["--ssh=false"];
  };

  # nftables, like desktop. With the iptables firewall, tailscaled's ts-input chain
  # sits first in INPUT and accepts everything arriving on tailscale0 before
  # nixos-fw sees it, so every port this laptop listens on was open to the whole
  # tailnet. nixos-fw's own nftables table is a separate base chain: tailscaled's
  # accept there does not stop this firewall's drop. No TCP port is open but SSH
  # from desktop (nixos-private).
  networking.nftables.enable = true;
  networking.firewall.enable = true;

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "25.05"; # Did you read the comment?

  xdg.portal = {
    enable = true;
    # extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };

  programs.hyprland = {
    enable = true;
    xwayland.enable = true;
    package = inputs.hyprland.packages."${pkgs.stdenv.hostPlatform.system}".hyprland;
    # portalPackage: modules/programs/hyprland/portal.nix
  };

  # hyprlock cannot authenticate without its pam service (HM only installs the binary)
  security.pam.services.hyprlock = {};

  # Fingerprint reader: Dell ControlVault 3+ (Broadcom 0a5c:5865, "58200"). Not in
  # stock libfprint; needs Dell's proprietary TOD module, which bundles the Citadel
  # firmware. The udev rules (power/control=auto for the sensor) come from the driver
  # too. Off: nothing uses it now. `local.fingerprint.enable = true` brings it back,
  # and modules/services/fingerprint.nix then lets only polkit-1 consult it.
  services.fprintd.tod = lib.mkIf config.local.fingerprint.enable {
    enable = true;
    driver = pkgs.libfprint-2-tod1-broadcom-cv3plus;
  };
  services.udev.packages = lib.mkIf config.local.fingerprint.enable [pkgs.libfprint-2-tod1-broadcom-cv3plus];

  # 1Password is the passkey provider: passkeys live in the vault, the Firefox
  # extension is unlocked through the desktop app, and the app unlocks with "system
  # authentication" = polkit -> PAM (the password, or a fingerprint when
  # local.fingerprint is on). polkitPolicyOwners installs the polkit action that
  # setting needs; the module also adds the setgid 1Password-BrowserSupport wrapper
  # the extension talks to. The app is NOT started with the session: it is rarely
  # needed and sat in RAM all day, so start it when a passkey prompt asks for it.
  programs._1password-gui = {
    enable = true;
    polkitPolicyOwners = ["nic"];
  };

  # The RTX 2000 Ada (AD107) gets NVIDIA's driver for CUDA (local photo work), in PRIME offload: the Intel Arc keeps
  # driving every display (all four connectors hang off it), and RTD3 lets the NVIDIA card power off while idle. On
  # nouveau it had Vulkan and OpenGL but no CUDA.
  services.xserver.videoDrivers = ["nvidia"];

  hardware = {
    # intel_gpu_top reads i915's PMU, which needs CAP_PERFMON: this installs it as a
    # capability wrapper, for the bar's GPU widget (home.nix).
    intel-gpu-tools.enable = true;
    graphics = {
      enable = true;
      extraPackages = with pkgs; [
        # iHD: VA-API video decoding on the Intel Arc for Firefox, qutebrowser and mpv;
        # libva picks it from the kernel driver. Without it, video decoded on the CPU.
        intel-media-driver
        vpl-gpu-rt
      ];
    };
    nvidia = {
      open = true; # the module's own suggestion for Turing and later
      modesetting.enable = true;
      # Keep GPU memory across suspend (hypridle suspends after 30 minutes, maybe mid-job): with 595's open modules
      # this preserves allocations through the kernel's suspend notifiers, with no nvidia-suspend services.
      powerManagement.enable = true;
      powerManagement.finegrained = true; # RTD3: lets the card power off while nothing uses it
      prime = {
        offload = {
          enable = true;
          enableOffloadCmd = true; # `nvidia-offload <app>` renders one app on the NVIDIA card
        };
        intelBusId = "PCI:0@0:2:0"; # lspci 00:02.0
        nvidiaBusId = "PCI:1@0:0:0"; # lspci 01:00.0
      };
    };
    cpu.intel.updateMicrocode = true;
    bluetooth = {
      # 5.88 fixes Bluetooth parser memory-safety bugs before nixpkgs catches up.
      # Its adapter.c already has #2283 (the #2282 discovery crash backport).
      # Refresh the readline patch for gatttool's upstream removal, keeping its
      # remaining link fixes. A new base version needs this override removed.
      package =
        if pkgs.bluez.version == "5.87"
        then
          pkgs.bluez.overrideAttrs (old: {
            version = "5.88";
            src = pkgs.fetchurl {
              url = "https://www.kernel.org/pub/linux/bluetooth/bluez-5.88.tar.xz";
              hash = "sha256-aVLDnrX4sO5xLMUKs7z/A74XxBDdl8pkD0hJ2aFlO6M=";
            };
            patches =
              map
              (patch:
                if builtins.baseNameOf (toString patch) == "lreadline.patch"
                then ./bluez-readline.patch
                else patch)
              (builtins.filter
                (patch: (patch.name or "") != "fix-uuid-discovery-segfault")
                (old.patches or []));
            # gatttool is no longer in 5.88; bluetoothctl provides GATT commands.
            postInstall =
              builtins.replaceStrings
              ["install -Dm755 attrib/gatttool $out/bin/gatttool"]
              [""]
              old.postInstall;
          })
        else throw "bluez ${pkgs.bluez.version}: precision's 5.88 source override was checked only against nixpkgs 5.87; if nixpkgs now has 5.88 or later, drop this override, otherwise review its patches; rerun README's AirPods call checks after switching";
      enable = true;
      powerOnBoot = true;
    };
    opentabletdriver.enable = true;
  };
  services.blueman.enable = true;

  services.thermald.enable = true;
  services.auto-cpufreq.enable = true;
  powerManagement.powertop.enable = true;

  # auto-cpufreq sets the CPU governor itself (by default performance on AC and
  # powersave on battery), so no fixed powerManagement.cpuFreqGovernor fights it.
  powerManagement.enable = true;

  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = with pkgs; [
    # Add any missing dynamic libraries for unpackaged programs
    # here, NOT in environment.systemPackages
    postgresql.lib
  ];

  programs.nh = {
    enable = true;
    clean.enable = true;
    # --keep-one: a gcroot per direnv project survives the age limit (direnv.nix)
    clean.extraArgs = "--keep-since 7d --keep 5 --keep-one";
    flake = "/home/nic/nixos";
  };

  hardware.uinput.enable = true;
  users.groups.uinput.members = ["nic"];
  users.groups.input.members = ["nic"];

  # The foot pedal's keyboard interface (PCsensor 3553:b001, factory keys a/b/c) is
  # read only by the foot-pedal user service (modules/programs/foot-pedal), so hide it
  # from libinput. Otherwise a press while that service (re)starts reaches Hyprland,
  # the service's exclusive grab then swallows the release, and the key auto-repeats.
  services.udev.extraRules = ''
    ACTION=="add|change", SUBSYSTEM=="input", KERNEL=="event*", ENV{ID_VENDOR_ID}=="3553", ENV{ID_MODEL_ID}=="b001", ENV{ID_USB_INTERFACE_NUM}=="00", ENV{LIBINPUT_IGNORE_DEVICE}="1"
  '';

  # The development database (modules/services/postgresql.nix): localhost only,
  # `peer` on its socket, passwords over TCP.
  local.postgresql.enable = true;

  # The Nerd Fonts are named directly by the terminal (alacritty, so Neovim and
  # zellij in it too) and by Waybar's stylesheet. Everything else (Firefox, GTK
  # apps, rofi, mako) uses fontconfig's generic families, left at NixOS's
  # defaults: DejaVu Sans, DejaVu Serif and DejaVu Sans Mono, with Noto Color
  # Emoji for emoji. That is the owner's choice, and what these machines always
  # showed: an older setting here meant to make InconsolataGo the default
  # everywhere, but misspelled its name, so it never applied.
  fonts = {
    packages = with pkgs; [
      nerd-fonts.inconsolata
      nerd-fonts.inconsolata-go
      nerd-fonts.fira-code
    ];

    fontDir.enable = true;
  };

  nix.settings = {
    # Not nic: a trusted user can do anything root can through the Nix daemon,
    # without sudo's password. The repo's own cache is trusted instead, so the
    # devShell's extra-substituter keeps working for an untrusted user.
    trusted-substituters = [
      "https://cache.nixos.org/"
      "https://nicnixos.cachix.org"
    ];
    substituters = [
      "https://hyprland.cachix.org"
      "https://devenv.cachix.org"
    ];
    trusted-public-keys = [
      "hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc="
      "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
      "nicnixos.cachix.org-1:360nRdjlB+ydcwCGF3V17ojXcvyWqz/SJ3hTarX6Pqs="
    ];
  };

  # Every `nix build` (`dev clippy`, `dev check`, `dev up`, `dev lint`) compiles
  # inside nix-daemon.service's cgroup, not the caller's: `nix build` compiles nothing
  # itself and hands the derivation to the daemon over a socket. Several agents each
  # running one, at ~20 GiB a build, used to fill all 62 GiB and freeze the desktop
  # solid. 50G (systemd's G is GiB) leaves ~12 GiB for the desktop with Slack and
  # Firefox open (it shows ~4.2 GiB used idle without them), so in a build storm the
  # cap, not earlyoom below, is what normally binds. Two 20 GiB builds fit.
  #
  # Deliberately no MemoryHigh below the cap. In an anonymous-memory VM experiment with
  # swap off, a 300M MemoryHigh under a 400M cap throttled the build for the whole five
  # minutes it was given without killing it, while the cap alone killed it in six
  # seconds. File-backed work can still hit reclaim stalls near the cap.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryMax = "50G";
    # At the cap the kernel OOM-kills processes in this cgroup, usually a compiler,
    # instead of letting builds crawl through the 68 GiB swap partition and drag the
    # desktop down with them.
    MemorySwapMax = 0;
    # So that one killed process does not make systemd stop the rest of the unit as
    # well. It does not choose which process the kernel kills. Already the default for a
    # Delegate=yes unit; spelled out so it does not hang on that.
    OOMPolicy = "continue";
  };

  # The backstop for what the cap above cannot see: `dev test` runs cargo nextest in the
  # agent's own shell, so it compiles inside the desktop session's cgroup. earlyoom
  # measures against its own "user memory" (available plus anonymous, ~60 GiB here; it
  # shrinks as tmpfs fills): below 5% available (~3 GiB) it sends SIGTERM, below half
  # that SIGKILL. Swap is ignored (100) for both: with 68 GiB of it, earlyoom would
  # otherwise wait for swap to fill, i.e. until the desktop had been thrashing for
  # minutes. The kill threshold must be set too: it defaults to half the term
  # threshold, 50%, and SIGKILL would wait for half the swap to fill.
  #
  # It kills the largest process by resident memory across the whole system
  # (--sort-by-rss): --prefer counts compilers, linkers and cargo 3 GiB bigger, --avoid
  # counts the browsers and agents 3 GiB smaller, --ignore excludes. These are biases,
  # not tiers: other work can be killed even while builds run. Ranking by memory rather
  # than oom_score matters here because systemd gives user services (pipewire,
  # wireplumber, the polkit agent, hypridle, the portals) oom_score_adj 200, which would
  # put those small services ahead of a big leaking process. The ignore list binds
  # earlyoom only, not the kernel's own OOM killer, and covers the named processes, not
  # their children.
  services.earlyoom = {
    enable = true;
    # earlyoom 1.9.0 takes a process whose adjusted RSS is 0 or less for a zombie main
    # thread and compares it by oom_score instead. With --sort-by-rss, --avoid puts every
    # avoided process under 3 GiB there, so Slack's renderer (oom_score_adj 300) won
    # over compilers and real hogs alike, the opposite of --avoid. Upstream fixed it in
    # cd65016e (issue #377), unreleased as of 1.9.0, the version nixpkgs ships; this
    # applies that one commit. Upstream master also sizes --prefer/--avoid at 30% of RAM
    # instead of 3 GiB, so a newer earlyoom fails evaluation here until the patch is
    # dropped and these sizes rechecked.
    package = pkgs.earlyoom.overrideAttrs (old: {
      patches =
        (old.patches or [])
        ++ (
          if old.version == "1.9.0"
          then [
            (pkgs.fetchpatch {
              name = "earlyoom-avoid-under-sort-by-rss.patch";
              url = "https://github.com/rfjakob/earlyoom/commit/cd65016ed7c4eb7a5cdf2826cc68e36e72fefde5.patch";
              hash = "sha256-2b5IKd/cKY52bRbIINZp0N27LBwLZ7529Lgyo+u6yrw=";
            })
          ]
          else throw "earlyoom ${old.version} should include upstream's --avoid fix: drop the patch in hosts/precision/configuration.nix, and recheck the --prefer/--avoid sizes there and in README.md"
        );
    });
    freeMemThreshold = 5;
    freeSwapThreshold = 100;
    freeSwapKillThreshold = 100;
    # earlyoom matches /proc/PID/comm, which is truncated to 15 bytes. A literal dot is
    # written [.], not \.: systemd's word splitting of $EARLYOOM_ARGS processes
    # backslashes even inside quotes, eats the escape and leaves a wildcard.
    extraArgs = [
      "--sort-by-rss"
      # +3 GiB: compilers, linkers and cargo
      "--prefer"
      "^(rustc|clippy-driver|rustdoc|cargo|cargo-nextest|build-script-bu|cc1|cc1plus|collect2|ld|ld[.].*|lld|mold)$"
      # -3 GiB: Slack, Firefox (main and content processes, by the names it gives them)
      # and the coding agents, so a runaway tab can still be stopped
      "--avoid"
      "^(slack|[.]firefox-wrappe|firefox|forkserver|Isolated Web Co|Isolated Servic|Web Content|WebExtensions|Privileged Cont|RDD Process|Socket Process|Utility Process|GPU Process|omp( .*)?)$"
      # excluded: the compositor, the bar and the terminals themselves
      "--ignore"
      "^([.]Hyprland-wrapp|Hyprland|Xwayland|[.]waybar-wrapped|waybar|alacritty|zellij)$"
    ];
  };

  # nicnixos deliberately does NOT appear here. It only ever holds what this repo
  # builds, so a machine-wide substituter would add a lookup to every unrelated
  # `nix build` for a cache that cannot have the path. The cache is armed by the
  # flake devShell's own NIX_CONFIG instead — NOT by a flake `nixConfig`, which
  # would not have scoped it at all (nix persists that acceptance user-globally;
  # see the comment at the top of flake.nix). Likewise `cachix` is in that
  # devShell, not in systemPackages.
}
