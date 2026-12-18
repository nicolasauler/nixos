{pkgs, ...}: {
  programs.direnv = {
    enable = true;
    enableBashIntegration = true;
    enableNushellIntegration = true;
    nix-direnv = {
      enable = true;
      # nix-direnv 3.2.0 touches every `.direnv/flake-profile-*` on each load to
      # keep nh from collecting them, and that glob takes the watched `.rc` too.
      # Every other shell in the directory then sees the file change and
      # reloads, which touches it again, so the shells reload at every prompt.
      # Upstream removed the touch (nix-community/nix-direnv#790) after 3.2.0,
      # the latest release, and points to nh's `--keep-one` instead. Drop this
      # once nixpkgs ships a release with the fix.
      #
      # resholve builds the package in two steps, and only the first one
      # (`src` of the second) builds from the source tree.
      package = pkgs.nix-direnv.overrideAttrs (old: {
        src = old.src.overrideAttrs (unresolved: {
          patches =
            (unresolved.patches or [])
            ++ [
              (pkgs.fetchpatch {
                url = "https://github.com/nix-community/nix-direnv/commit/8c7ebb294d997bc1720ddf3f7ee9ed27c290a0e6.patch";
                includes = ["direnvrc"];
                hash = "sha256-nhIKPK3Mw6y3Ef5c0M51Pm1IAyeWPm1qeA++UXUfbY4=";
              })
            ];
        });
      });
    };
  };
}
