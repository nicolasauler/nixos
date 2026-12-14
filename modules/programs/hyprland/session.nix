# How a Hyprland session starts and stops, shared by every host's Hyprland module.
#
# Logging in on tty1 starts Hyprland; every other TTY stays a plain shell, so a
# broken session never locks you out (Ctrl+Alt+F2, log in, fix, switch).
#
# Hyprland (0.57 and later) runs the session's systemd side itself when nothing
# else launched it: it imports WAYLAND_DISPLAY and friends into the systemd and
# D-Bus activation environments, starts its own hyprland-session.target (shipped
# in the package, found through /run/current-system/sw/share/systemd/user), which
# binds graphical-session.target, and stops graphical-session.target on exit. The
# session's services (hypridle, the polkit agent, cliphist, talkd, ...) are
# WantedBy and PartOf graphical-session.target, so that is what starts them.
{
  config,
  lib,
  ...
}: {
  # Home Manager's integration did all of the above a second time: its startup
  # hook re-imported the environment and then stopped and restarted
  # hyprland-session.target, which took graphical-session.target and every
  # session service down and up again right after login (hyprwm/Hyprland#15688),
  # and its own hyprland-session.target shadowed Hyprland's. Hyprland's wiki
  # (Configuring/Extra/Systemd) says to drop it.
  wayland.windowManager.hyprland.systemd.enable = false;

  # Runs from ~/.profile, which bash reads for login shells only and before
  # ~/.bashrc, so before the zellij auto-start there. `exec` makes Hyprland the
  # session: quitting it logs out instead of leaving a shell on tty1.
  # start-hyprland, not Hyprland: it is the launcher Hyprland expects (Hyprland
  # warns when started without it) and restarts Hyprland in safe mode after a
  # crash. The checks keep it to a person at tty1 with no Hyprland running yet:
  # interactive (Home Manager's activation runs a non-interactive login shell),
  # stdin on tty1 itself rather than an inherited XDG_VTNR, and no live Hyprland
  # instance of this user (`hyprctl instances` checks each lock file's process,
  # so a crashed session's leftovers don't count).
  programs.bash.profileExtra = let
    hyprland = config.wayland.windowManager.hyprland.finalPackage;
  in ''
    if [[ $- == *i* && $(tty) == /dev/tty1 && -z $(${lib.getExe' hyprland "hyprctl"} instances) ]]; then
      exec ${lib.getExe' hyprland "start-hyprland"}
    fi
  '';
}
