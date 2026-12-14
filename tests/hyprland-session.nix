# Behavioural proof of modules/programs/hyprland/session.nix: logging in on tty1
# starts Hyprland through start-hyprland, Hyprland's own hyprland-session.target
# (the packaged one, Home Manager's being off) brings up graphical-session.target
# and the session's services once, and quitting Hyprland stops them. Other TTYs
# stay plain shells.
#
# The probe service is hypridle as the hosts configure it through Home Manager:
# WantedBy and PartOf graphical-session.target, with ConditionEnvironment=
# WAYLAND_DISPLAY, so it only starts if Hyprland imported its environment into
# the systemd user manager before the target pulled it in. Hyprland spawns the
# import and the target start as two concurrent processes, so the session runs
# several times on four CPUs; 64 sessions in a row on one and four CPUs never
# lost that ordering.
#
# Hyprland renders with Mesa's software rasteriser on a virtio GPU. Each session
# ends with `loginctl terminate-user` after Hyprland has stopped the session:
# this Hyprland revision segfaults in its own cleanup there, after stopping
# graphical-session.target, and start-hyprland then restarts it in safe mode.
#
# No private input and no credential: the user has no password and logs in on
# tty1 through getty's autologin, which is a real login(1) session (pam_systemd,
# a login shell), so it holds nothing worth keeping out of a public cache.
{
  pkgs,
  home-manager,
  hyprland,
}: let
  user = "nic";
  sessions = 10;
in
  pkgs.testers.runNixOSTest {
    name = "hyprland-session";

    nodes.machine = {config, ...}: {
      imports = [home-manager.nixosModules.home-manager];

      users.users.${user}.isNormalUser = true;
      services.getty.autologinUser = user;

      programs.hyprland = {
        enable = true;
        package = hyprland.packages.${pkgs.stdenv.hostPlatform.system}.hyprland;
        portalPackage = hyprland.packages.${pkgs.stdenv.hostPlatform.system}.xdg-desktop-portal-hyprland;
      };

      home-manager.useGlobalPkgs = true;
      home-manager.users.${user} = {osConfig, ...}: {
        imports = [../modules/programs/hyprland/session.nix];
        home.stateVersion = "25.05";
        programs.bash.enable = true;
        wayland.windowManager.hyprland = {
          enable = true;
          package = osConfig.programs.hyprland.package;
          portalPackage = osConfig.programs.hyprland.portalPackage;
          configType = "lua";
          extraLuaFiles."main" = pkgs.writeText "main.lua" ''
            hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })
          '';
        };
        services.hypridle = {
          enable = true;
          settings.general.lock_cmd = "true";
        };
      };

      virtualisation.qemu.options = ["-vga none -device virtio-gpu-pci"];
      virtualisation.memorySize = 2048;
      virtualisation.cores = 4;
    };

    testScript = ''
      from datetime import timedelta

      # Only a Hyprland started by start-hyprland has this argument: the launcher
      # passes it the watchdog pipe. -u keeps the test driver's own shell out.
      hyprland = "pgrep -u ${user} -f -- --watchdog-fd"

      def user_systemctl(args):
          return machine.succeed(f"systemctl --user -M ${user}@ {args}")

      start_all()
      machine.wait_for_unit("multi-user.target")

      def manager_log(pattern):
          """Lines matching pattern logged by the current user manager."""
          pid = machine.succeed("systemctl show -P MainPID user@1000.service").strip()
          return int(machine.succeed(f"journalctl -b -o cat _PID={pid} | grep -c '^{pattern}' || true"))

      for n in range(1, ${toString sessions} + 1):
          with subtest(f"session {n}: tty1 login starts Hyprland and its session"):
              machine.wait_until_succeeds(hyprland, timeout=timedelta(seconds=120))
              parent = machine.succeed(f"ps -o comm= -p $(ps -o ppid= -p $({hyprland}))").strip()
              assert parent == "start-hyprland", parent
              machine.wait_until_succeeds(
                  "systemctl --user -M ${user}@ is-active hyprland-session.target graphical-session.target",
                  timeout=timedelta(seconds=60),
              )
              # Hyprland's own target, not one from Home Manager.
              path = user_systemctl("show -P FragmentPath hyprland-session.target").strip()
              assert path.endswith("/share/systemd/user/hyprland-session.target"), path
              assert "/.config/" not in path, path
              machine.wait_until_succeeds(
                  "systemctl --user -M ${user}@ is-active hypridle.service",
                  timeout=timedelta(seconds=30),
              )
              # Started once and never stopped: nothing restarted the session.
              assert manager_log("Reached target Hyprland session") == 1
              assert manager_log("Stopped target Current graphical user session") == 0

          with subtest(f"session {n}: quitting Hyprland stops graphical-session.target"):
              machine.succeed(f"kill -TERM $({hyprland})")
              machine.wait_until_succeeds(
                  "[ $(journalctl -b -o cat _PID=$(systemctl show -P MainPID user@1000.service)"
                  " | grep -c '^Stopped hypridle') -ge 1 ]",
                  timeout=timedelta(seconds=60),
              )
              assert manager_log("Stopped target Current graphical user session") == 1
              # Then end the login outright, for a fresh user manager next time
              # (see the top of this file).
              machine.succeed("loginctl terminate-user ${user}")
              machine.wait_until_fails("pgrep -u ${user} -x start-hyprland", timeout=timedelta(seconds=60))
              machine.wait_until_fails("systemctl is-active user@1000.service", timeout=timedelta(seconds=60))

      with subtest("other TTYs stay plain shells"):
          # Autologin covers every getty, so tty2 logs the same user in with the
          # same login profile; only tty1 may start Hyprland.
          machine.wait_until_succeeds(hyprland, timeout=timedelta(seconds=120))
          machine.send_key("ctrl-alt-f2")
          machine.wait_until_tty_matches("2", "${user}@machine")
          machine.sleep(5)
          assert machine.succeed(f"{hyprland} | wc -l").strip() == "1"
          assert machine.succeed("pgrep -c -u ${user} -x start-hyprland").strip() == "1"
    '';
  }
