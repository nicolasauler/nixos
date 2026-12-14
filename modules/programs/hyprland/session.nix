# How a Hyprland session starts and stops, shared by every host's Hyprland module.
#
# Logging in on tty1 starts Hyprland; every other TTY stays a plain shell, so a
# broken session never locks you out (Ctrl+Alt+F2, log in, fix, switch).
#
# Home Manager owns the session target: its hook imports the environment before
# starting it. Hyprland's built-in import and target start race each other, which
# can skip hypridle's WAYLAND_DISPLAY condition and leave idle locking disabled.
{
  config,
  lib,
  ...
}: {
  # Apply to manual starts from other TTYs too, not just the tty1 auto-start.
  # With this set Hyprland neither starts nor stops the session target.
  home.sessionVariables.HYPRLAND_NO_SD_TARGET = "1";
  # ~/.bashrc runs too late for the compositor and services it launches.
  home.sessionPath = ["$HOME/.local/bin"];

  wayland.windowManager.hyprland.systemd = {
    enable = true;
    # HM chains these after dbus-update-activation-environment with &&.
    # Never stop a freshly started graphical session just to start it again.
    extraCommands = ["systemctl --user start hyprland-session.target"];
    variables = [
      "DISPLAY"
      "WAYLAND_DISPLAY"
      "HYPRLAND_INSTANCE_SIGNATURE"
      "XDG_CURRENT_DESKTOP"
      "XDG_SESSION_TYPE"
      "PATH"
      "XDG_DATA_DIRS"
      "QT_QPA_PLATFORMTHEME"
    ];
  };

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
    if [[ $- == *i* ]] && shopt -q login_shell && [[ $(tty) == /dev/tty1 ]]; then
      if hyprland_instances=$(${lib.getExe' hyprland "hyprctl"} instances); then
        if [[ -z $hyprland_instances ]]; then
          exec ${lib.getExe' hyprland "start-hyprland"}
        fi
      else
        printf '%s\n' 'Hyprland auto-start skipped: could not check running instances.' >&2
      fi
      unset hyprland_instances
    fi
  '';
}
