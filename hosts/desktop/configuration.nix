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
    ../../modules/services/audiobox-defaults.nix
    inputs.home-manager.nixosModules.default
    # Config kept out of this public repo (see flake.nix).
    inputs.nixos-private.nixosModules.desktop
    ../../modules/services/otel
    ../../modules/services/prometheus.nix
    ../../modules/services/postgresql.nix
    ../../modules/services/ollama.nix
    ../../modules/services/kanata-ek68.nix
    ../../modules/programs/steam.nix
    ../../modules/system/baseline.nix
  ];

  # certus-infra's observability stack (flake.nix imports it): off. Its Tempo
  # config predates Tempo 3 and fails on every activation, and its Mimir finds no
  # address for its store-gateway ring. Turn it back on here once they are
  # migrated.
  certus.observability.enable = false;

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "desktop"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = true;
  # systemd-resolved gives Tailscale per-link split DNS: only *.ts.net goes to
  # MagicDNS (100.100.100.100). Without it tailscaled becomes the sole resolver
  # in resolv.conf and all DNS dies whenever it loses its upstream (link flap,
  # resume, tailnet hiccup).
  services.resolved.enable = true;
  # Everything else goes over DNS-over-TLS to Quad9, so nothing between here and
  # Quad9 can read or forge a lookup. NetworkManager no longer hands resolved the
  # router's DNS server, which would otherwise be asked the same questions in
  # plain text. The cost: names only the LAN knows (the router's own name) don't
  # resolve. tailscale0 keeps its own unencrypted server inside the tunnel, set
  # by tailscaled per link. desktop only: precision meets hotel and airport
  # logins, which need the network's own DNS.
  # mkForce: NixOS's resolved module sets "systemd-resolved" here itself.
  networking.networkmanager.dns = lib.mkForce "none";
  services.resolved.settings.Resolve = {
    # LLMNR answers name queries from anyone on the LAN; nothing here uses it.
    LLMNR = false;
    DNS = [
      "9.9.9.9#dns.quad9.net"
      "149.112.112.112#dns.quad9.net"
      "2620:fe::fe#dns.quad9.net"
      "2620:fe::9#dns.quad9.net"
    ];
    DNSOverTLS = true;
    Domains = ["~."];
  };

  # Set your time zone.
  time.timeZone = "America/Sao_Paulo";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_GB.UTF-8";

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
  #   layout = "us";
  #   xkbVariant = "altgr-intl";
  # };

  services.xserver.xkb.extraLayouts.dh = {
    description = "attempt at colemak-dh";
    languages = ["eng"];
    symbolsFile = ../../symbols/colemakdh;
  };

  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  console.keyMap = "us";

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.nic = {
    isNormalUser = true;
    description = "nic";
    # Not docker: its socket is root without a password (use `sudo docker`, or
    # rootless podman). Not input/uinput: nothing on desktop reads or injects
    # input as nic, and the tablet driver gets /dev/uinput through uaccess.
    extraGroups = ["networkmanager" "wheel" "dialout"];
    packages = with pkgs; [];
  };

  # Allow unfree packages
  # nixpkgs.config.allowUnfree = true;

  home-manager = {
    extraSpecialArgs = {inherit inputs;};
    users = {
      "nic" = import ./home.nix;
    };
    backupFileExtension = "backup";
  };

  virtualisation.docker = {
    enable = true;
    # A published port binds 127.0.0.1 unless the container asks for another
    # address: Docker's own forwarding rules would otherwise put it on the LAN and
    # the tailnet past this host's firewall. `ip` covers the default bridge only;
    # default-network-opts covers networks created later (Compose's own, say).
    # Existing networks and containers keep their bindings until recreated.
    daemon.settings = {
      ip = "127.0.0.1";
      default-network-opts.bridge."com.docker.network.bridge.host_binding_ipv4" = "127.0.0.1";
    };
  };
  virtualisation.podman.enable = true;

  # Docker turns IPv4 forwarding on, and the firewall's forward chain filters
  # nothing by default: Docker restricts traffic to and from its containers,
  # but transit between the other interfaces (the LAN and the tailnet) was not
  # filtered at all. Filter it, and let new connections through only from the
  # containers' own bridges; replies and published ports come through the
  # chain's established and DNAT accepts, and Docker's own rules still apply.
  networking.firewall.filterForward = true;
  networking.firewall.extraForwardRules = ''
    iifname "docker0" accept comment "Docker's default bridge"
    iifname "br-*" accept comment "networks Docker and Compose create"
    iifname "podman*" accept comment "rootful podman's bridges"
  '';

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    bat
    discord
    dust
    firefox
    fzf
    grim
    htop
    keepassxc
    keymapp
    mako
    # networkmanagerapplet
    nix-output-monitor
    pavucontrol
    playerctl
    procs
    ripgrep
    # rofi
    slurp
    sxiv
    tailscale
    tree-sitter
    # vale
    vscode-extensions.vadimcn.vscode-lldb
    wl-clipboard
    xdg-utils
    xournalpp
  ];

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

  # SSH from precision, and only from precision: the mirror of precision's sshd.
  # Three gates, all required. The firewall rules nixos-private adds accept port 22
  # on tailscale0 from precision's tailnet addresses and drop it from everywhere
  # else; sshd's AllowUsers (also nixos-private) admits nic from those addresses
  # alone; and login takes precision's key AND nic's account password.
  services.openssh = {
    enable = true;
    # The module's default (true) adds 22 to the global allowed ports, and NixOS's
    # nftables firewall emits those accepts before extraInputRules, so the drop
    # would never be reached.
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
  # precision's ~/.ssh/id_ed25519.pub.
  users.users.nic.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOvd+vu/N2gNxGjdAbEnzV7sUH1zmCYpQW61LzY6WiEj"
  ];
  # nixos-private sets AllowUsers; without it, sshd here would take precision's
  # key from anywhere the firewall lets through, and evaluation would not notice.
  assertions = [
    {
      assertion = config.services.openssh.settings.AllowUsers != null;
      message = "desktop: services.openssh.settings.AllowUsers is unset. nixos-private sets it to precision's tailnet addresses.";
    }
  ];
  services.tailscale = {
    enable = true;
    # Tailscale's own SSH server would answer port 22 on the tailnet itself, past
    # sshd and all three gates. It is a persisted setting, so state it here.
    extraSetFlags = ["--ssh=false"];
  };
  # precision accepts SSH from this host's tailnet addresses, and nixos-private
  # pins its host key, under its tailnet name and addresses, so `ssh precision`
  # never asks to trust it.

  # No port is open but SSH from precision (nixos-private).
  networking.nftables.enable = true;
  networking.firewall.enable = true;
  # Password guesses reach sshd only after precision's key, so the limit can be
  # generous to typos: ten failures in ten minutes ban the address for ten, and
  # each repeat ban lasts longer.
  services.fail2ban = {
    enable = true;
    maxretry = 10;
    bantime-increment.enable = true;
  };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "23.11"; # Did you read the comment?

  xdg.portal = {
    enable = true;
    # extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
    # extraPortals = with pkgs; [xdg-desktop-portal-hyprland];
  };

  programs.uwsm = {
    enable = true;
  };

  programs.hyprland = {
    enable = true;
    withUWSM = true;
    xwayland.enable = true;
    package = inputs.hyprland.packages.${pkgs.stdenv.hostPlatform.system}.hyprland;
    portalPackage = inputs.hyprland.packages.${pkgs.stdenv.hostPlatform.system}.xdg-desktop-portal-hyprland;
  };

  # hyprlock cannot authenticate without its pam service (HM only installs the binary)
  security.pam.services.hyprlock = {};

  services.xserver.videoDrivers = ["nvidia"];
  hardware = {
    enableAllFirmware = true;

    graphics.enable = true;

    nvidia = {
      modesetting.enable = true;
      open = true; # the module's own suggestion for Turing and later; this is Ampere
      nvidiaSettings = true;
    };

    opentabletdriver.enable = true;
  };

  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = with pkgs; [
    # Add any missing dynamic libraries for unpackaged programs
    # here, NOT in environment.systemPackages
    postgresql.lib
  ];

  programs.nh = {
    enable = true;
    clean.enable = true;
    clean.extraArgs = "--keep-since 7d --keep 10";
    flake = "/home/nic/nixos";
  };

  # Loads the uinput module. Nothing here needs nic in its group: the tablet driver
  # gets /dev/uinput through uaccess (OpenTabletDriver's udev rules).
  hardware.uinput.enable = true;

  fonts = {
    packages = with pkgs; [
      nerd-fonts.inconsolata
      nerd-fonts.inconsolata-go
      nerd-fonts.fira-code
      noto-fonts-color-emoji
    ];

    fontconfig = {
      defaultFonts = {
        serif = ["InconsolataGo Nerd Font"];
        sansSerif = ["InconsolataGo Nerd Font"];
        monospace = ["InconsolataGo Nerd Font Mono"];
        emoji = ["Noto Color Emoji"];
      };
    };

    fontDir.enable = true;
  };

  # stylix = {
  #   enable = true;
  #   targets.nixvim.enable = false;

  #   base16Scheme = "${pkgs.base16-schemes}/share/themes/gruvbox-dark-medium.yaml";

  #   fonts = {
  #     serif = {
  #       package = pkgs.nerd-fonts.inconsolata-go;
  #       name = "InconsolataGo Nerd Font";
  #     };
  #     sansSerif = {
  #       package = pkgs.nerd-fonts.inconsolata-go;
  #       name = "InconsolataGo Nerd Font";
  #     };
  #     monospace = {
  #       package = pkgs.nerd-fonts.inconsolata-go;
  #       name = "InconsolataGo Nerd Font Mono";
  #     };
  #     emoji = {
  #       package = pkgs.nerd-fonts.inconsolata-go;
  #       name = "InconsolataGo Nerd Font";
  #     };
  #   };
  # };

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
      "https://nix-community.cachix.org"
    ];
    trusted-public-keys = [
      "hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc="
      "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "nicnixos.cachix.org-1:360nRdjlB+ydcwCGF3V17ojXcvyWqz/SJ3hTarX6Pqs="
    ];
  };
}
