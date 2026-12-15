# Hyprland's portal for both hosts: the flake's, to match the flake's Hyprland.
# Hyprland's wiki says to keep the two in sync, and 0.57's workspace sharing is
# split between them.
#
# Its file picker (the dialog behind every "Open" and "Upload" button) lists
# every folder before any file, whatever column it sorts by, so in a folder with
# thousands of subfolders the newest file sits below all of them. The patch
# sorts folders and files together by the chosen column. Folders have no size,
# so they sort as empty by size.
{
  inputs,
  pkgs,
  ...
}: {
  programs.hyprland.portalPackage = inputs.hyprland.packages.${pkgs.stdenv.hostPlatform.system}.xdg-desktop-portal-hyprland.overrideAttrs (old: {
    patches = (old.patches or []) ++ [./file-picker-sort.patch];
  });
}
