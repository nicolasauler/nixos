_: {
  programs.direnv = {
    enable = true;
    enableBashIntegration = true;
    enableNushellIntegration = true;
    # nix-direnv 4.0.0 stopped touching its `.direnv/flake-profile-*` gcroots on
    # each load (nix-community/nix-direnv#790; the touch also hit the watched
    # `.rc`, so every shell in the directory reloaded at each prompt). The hosts'
    # `nh clean --keep-one` keeps one per project past the age limit instead.
    nix-direnv.enable = true;
  };
}
