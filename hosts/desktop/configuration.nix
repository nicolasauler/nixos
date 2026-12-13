# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).
{
  pkgs,
  inputs,
  ...
}: {
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
    ../../modules/services/audiobox-defaults.nix
    inputs.home-manager.nixosModules.default
    # Config kept out of this public repo (see flake.nix).
    inputs.nixos-private.nixosModules.desktop
    ../../modules/services/otel
    ../../modules/services/prometheus.nix
    ../../modules/services/promtail.nix
    ../../modules/services/postgresql.nix
    ../../modules/services/ollama.nix
    ../../modules/services/kanata-ek68.nix
    ../../modules/programs/steam.nix
  ];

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
  # MagicDNS (100.100.100.100); everything else uses the DHCP resolver directly.
  # Without it tailscaled becomes the sole resolver in resolv.conf and all DNS
  # dies whenever it loses its upstream (link flap, resume, tailnet hiccup).
  services.resolved.enable = true;
  networking.networkmanager.dns = "systemd-resolved";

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

  security.sudo.extraRules = [
    {
      users = ["nic"];
      commands = [
        {
          command = "/home/nic/certus/ninja.git/*/target/debug/ninja";
          options = ["NOPASSWD" "SETENV"];
        }
        {
          command = "/home/nic/certus/ninja.git/*/target/release/ninja";
          options = ["NOPASSWD" "SETENV"];
        }
      ];
    }
  ];

  console.keyMap = "us";

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.nic = {
    isNormalUser = true;
    description = "nic";
    extraGroups = ["networkmanager" "wheel" "docker" "uinput" "dialout"];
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

  virtualisation.docker.enable = true;
  virtualisation.podman.enable = true;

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

  # Enable the OpenSSH daemon.
  services.openssh.enable = true;
  # Port 22 only through the input rules nixos-private adds, which accept it from
  # precision's tailnet address and drop it from everywhere else. The module's
  # default (true) adds 22 to the global allowed ports, and NixOS's nftables
  # firewall emits those accepts before extraInputRules, so that drop was never
  # reached.
  services.openssh.openFirewall = false;
  services.tailscale.enable = true;
  # precision accepts SSH from this host's tailnet addresses, and nixos-private
  # pins its host key, under its tailnet name and addresses, so `ssh precision`
  # never asks to trust it.

  # Open ports in the firewall.
  networking.nftables.enable = true;
  networking.firewall = {
    enable = true;
    # allowedTCPPorts = [8000 9000];
    extraInputRules = ''
      ip saddr 192.168.15.0/24 tcp dport 9000 accept comment "only on local network"
      tcp dport 9000 drop comment "drop all other accesses to port 9000"
    '';
  };
  services.fail2ban.enable = true;
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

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
      open = false;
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

  hardware.uinput.enable = true;
  users.groups.uinput.members = ["nic"];
  users.groups.input.members = ["nic"];

  ## ZSA Voyager
  hardware.keyboard.zsa.enable = true;

  fonts = {
    packages = with pkgs; [
      nerd-fonts.inconsolata
      nerd-fonts.inconsolata-go
      nerd-fonts.fira-code
    ];

    fontconfig = {
      defaultFonts = {
        serif = ["InconslataGo Nerd Font"];
        sansSerif = ["InconslataGo Nerd Font"];
        monospace = ["InconslataGo Nerd Font Mono"];
        emoji = ["InconslataGo Nerd Font"];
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
    trusted-users = [
      "nic"
    ];
    trusted-substituters = [
      "https://cache.nixos.org/"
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
    ];
  };
}
