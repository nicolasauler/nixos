{lib, ...}: {
  # All hosts use this one palette. Keep the evaluated gruvbox-dark-medium
  # colors locally rather than depending on the archived nix-colors catalog.
  # Authors: Dawid Kurek (dawikur@gmail.com), morhetz (github.com/morhetz/gruvbox).
  options.colorScheme.palette = lib.mkOption {
    description = "The shared Gruvbox dark, medium palette (hex colors without #).";
    type = lib.types.attrsOf (lib.types.strMatching "[0-9a-fA-F]{6}");
    readOnly = true;
    default = {
      base00 = "282828";
      base01 = "3c3836";
      base02 = "504945";
      base03 = "665c54";
      base04 = "bdae93";
      base05 = "d5c4a1";
      base06 = "ebdbb2";
      base07 = "fbf1c7";
      base08 = "fb4934";
      base09 = "fe8019";
      base0A = "fabd2f";
      base0B = "b8bb26";
      base0C = "8ec07c";
      base0D = "83a598";
      base0E = "d3869b";
      base0F = "d65d0e";
    };
  };
}
