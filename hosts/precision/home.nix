{
  config,
  lib,
  osConfig,
  pkgs,
  waybarLabel,
  ...
}: let
  waybarGpu = import ./waybar-gpu.nix {
    inherit pkgs;
    # hardware.intel-gpu-tools in configuration.nix: intel_gpu_top with CAP_PERFMON.
    intelGpuTop = "${osConfig.security.wrapperDir}/intel_gpu_top";
  };
in {
  imports = [
    ../../modules/home/color-scheme.nix
    ../../modules/programs/alacritty.nix
    ../../modules/programs/cliphist.nix
    ../../modules/programs/direnv.nix
    ../../modules/programs/firefox-session-snapshots.nix
    ../../modules/programs/foot-pedal
    ../../modules/programs/git
    ../../modules/programs/jujutsu.nix
    # ../../modules/programs/gtk.nix
    ../../modules/programs/hyprland/hyprland_note.nix
    ../../modules/programs/hyprlock.nix
    ../../modules/programs/hypridle_note.nix
    ../../modules/programs/mako.nix
    ../../modules/programs/nixvim
    ../../modules/programs/nushell.nix
    ../../modules/programs/nix-index.nix
    ../../modules/programs/otd-screen.nix
    ../../modules/programs/qutebrowser.nix
    ../../modules/programs/rofi.nix
    ../../modules/home/nixpkgs.nix
    ../../modules/programs/shell-aliases.nix
    ../../modules/programs/starship.nix
    ../../modules/programs/talkd
    ../../modules/programs/voyager-help
    ../../modules/programs/waybar/waybar.nix
    ../../modules/programs/zathura.nix
    ../../modules/programs/zellij.nix
  ];

  programs.waybar.settings.mainBar = {
    # The GPU and the sensors close the hardware block, before the status modules.
    modules-right = lib.mkMerge [
      (lib.mkOrder 600 ["custom/gpu" "temperature#cpu" "temperature#nvme"])
      (lib.mkAfter ["battery"])
    ];
    "custom/gpu" = {
      exec = "exec ${lib.getExe waybarGpu}";
      return-type = "json";
      format = "${waybarLabel "GPU"} {text}";
      escape = true;
      restart-interval = 10;
      exec-on-event = false;
    };
    "temperature#cpu" = {
      interval = 5;
      hwmon-path-abs = "/sys/devices/platform/coretemp.0/hwmon";
      input-filename = "temp1_input"; # coretemp: Package id 0
      # Waybar otherwise silently falls back to the unrelated ACPI zone 0.
      # At startup/reload, a missing sensor must disable the widget, not invent a value.
      thermal-zone = -1;
      format = "${waybarLabel "CPU"} {temperatureC}°C";
      warning-threshold = 90;
      critical-threshold = 100;
      tooltip-format = "CPU package {temperatureC}°C (coretemp, Package id 0)";
    };
    "temperature#nvme" = {
      interval = 30;
      hwmon-path-abs = "/sys/class/nvme/nvme0";
      input-filename = "temp1_input"; # nvme0: Composite
      thermal-zone = -1;
      format = "${waybarLabel "SSD"} {temperatureC}°C";
      warning-threshold = 70;
      critical-threshold = 80;
      tooltip-format = "NVMe controller 0 composite temperature: {temperatureC}°C";
    };
  };

  # Home Manager needs a bit of information about you and the paths it should
  # manage.
  home.username = "nic";
  home.homeDirectory = "/home/nic";

  # This value determines the Home Manager release that your configuration is
  # compatible with. This helps avoid breakage when a new Home Manager release
  # introduces backwards incompatible changes.
  #
  # You should not change this value, even if you update Home Manager. If you do
  # want to update the value, then make sure to first check the Home Manager
  # release notes.
  home.stateVersion = "25.05"; # Please read the comment before changing.

  # The home.packages option allows you to install Nix packages into your
  # environment.
  home.packages = [
    # pkgs.brightnessctl # for the commented-out brightness binds + hypridle dim listeners
    # # Adds the 'hello' command to your environment. It prints a friendly
    # # "Hello, world!" when run.
    # pkgs.hello
    # pkgs.adwaita-qt

    # # It is sometimes useful to fine-tune packages, for example, by applying
    # # overrides. You can do that directly here, just don't forget the
    # # parentheses. Maybe you want to install Nerd Fonts with a limited number of
    # # fonts?
    # (
    #   pkgs.nerdfonts.override
    #   {
    #     fonts = ["Inconsolata" "InconsolataGo" "FiraCode"];
    #   }
    # )

    # # You can also create simple shell scripts directly inside your
    # # configuration. For example, this adds a command 'my-hello' to your
    # # environment:
    # (pkgs.writeShellScriptBin "my-hello" ''
    #   echo "Hello, ${config.home.username}!"
    # '')
  ];

  # Home Manager is pretty good at managing dotfiles. The primary way to manage
  # plain files is through 'home.file'.
  home.file = {
    # # Building this configuration will create a copy of 'dotfiles/screenrc' in
    # # the Nix store. Activating the configuration will then make '~/.screenrc' a
    # # symlink to the Nix store copy.
    # ".screenrc".source = dotfiles/screenrc;

    # # You can also set the file content immediately.
    # ".gradle/gradle.properties".text = ''
    #   org.gradle.console=verbose
    #   org.gradle.daemon.idletimeout=3600000
    # '';
  };

  # Home Manager can also manage your environment variables through
  # 'home.sessionVariables'. If you don't want to manage your shell through Home
  # Manager then you have to manually source 'hm-session-vars.sh' located at
  # either
  #
  #  ~/.nix-profile/etc/profile.d/hm-session-vars.sh
  #
  # or
  #
  #  ~/.local/state/nix/profiles/profile/etc/profile.d/hm-session-vars.sh
  #
  # or
  #
  #  /etc/profiles/per-user/nic/etc/profile.d/hm-session-vars.sh
  #
  home.sessionVariables = {
    # EDITOR = "emacs";
    BROWSER = "firefox";
    # BROWSER = "${lib.getExe pkgs.firefox-wayland}";
  };

  programs.home-manager.enable = true;

  programs.bash = {
    enable = true;
    enableCompletion = true;
    # initExtra, not bashrcExtra: bashrcExtra also runs in non-interactive shells, and
    # home-manager's activation at boot runs a login shell that sources ~/.bashrc. The
    # auto-start then launched zellij with no terminal: its client panicked, and the
    # server it had spawned, with a nu pane, sat in RAM until shutdown.
    initExtra = ''
      eval "$(zellij setup --generate-auto-start bash)"
    '';
    # eval "$(zoxide init bash)"
    # eval "$(starship init bash)"
  };

  services.ssh-agent.enable = true;

  # qt = {
  #   enable = true;
  #   platformTheme.name = "gtk";
  #   style.name = "adwaita-dark";
  # };

  xdg.userDirs = {
    enable = true;
    # nothing reads the XDG_*_DIR env vars; apps use user-dirs.dirs, which is still generated
    setSessionVariables = false;
  };
  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "default-web-browser" = ["firefox.desktop"];
      "text/html" = ["firefox.desktop"];
      "text/xml" = ["firefox.desktop"];
      "x-scheme-handler/http" = ["firefox.desktop"];
      "x-scheme-handler/https" = ["firefox.desktop"];
      "x-scheme-handler/about" = ["firefox.desktop"];
      "x-scheme-handler/unknown" = ["firefox.desktop"];
    };
  };
}
