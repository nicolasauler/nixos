# Real tty logins and a deterministic import/start race. Both imports are held
# at test-only gates: the native target starts before WAYLAND_DISPLAY is ready.
# HM's default import → stop → start must recover hypridle while the native
# import remains blocked. No compositor rebuild or timing gamble.
#
# The pinned compositor can crash in toolkit cleanup under software rendering.
# Check target/service shutdown first, then terminate the login between cases.
{
  pkgs,
  home-manager,
  hyprland,
}: let
  user = "nic";
  sessions = 3;
  importGate = pkgs.writeShellScript "wait-for-session-import" ''
    set -eu
    touch "$XDG_RUNTIME_DIR/$1-waiting"
    for attempt in $(seq 1 300); do
      if test -e "$XDG_RUNTIME_DIR/$1-release"; then
        exit 0
      fi
      sleep 0.1
    done
    echo "Timed out waiting for $1 release" >&2
    exit 1
  '';
  delayedDbusUpdate = pkgs.writeShellScript "delayed-dbus-update" ''
    ${importGate} hm-import || exit 1
    exec ${pkgs.dbus}/bin/dbus-update-activation-environment "$@"
  '';
  delayedDbus = pkgs.symlinkJoin {
    name = "dbus-delayed-session-import";
    paths = [pkgs.dbus];
    postBuild = ''
      rm "$out/bin/dbus-update-activation-environment"
      ln -s ${delayedDbusUpdate} "$out/bin/dbus-update-activation-environment"
    '';
  };
  delayedSystemctl = pkgs.writeShellScriptBin "systemctl" ''
    for arg in "$@"; do
      if test "$arg" = import-environment; then
        ${importGate} compositor-import || exit 1
        break
      fi
    done
    exec ${pkgs.systemd}/bin/systemctl "$@"
  '';
in
  pkgs.testers.runNixOSTest {
    name = "hyprland-session";

    nodes.machine = {lib, ...}: {
      imports = [home-manager.nixosModules.home-manager];

      users.users.${user}.isNormalUser = true;
      services.getty.autologinUser = user;
      # Skipped at boot, then explicitly started after the rescue-shell test.
      systemd.services."getty@".serviceConfig.ExecCondition = "${pkgs.writeShellScript "hold-tty1" ''
        test "$1" != tty1 || test -e /run/allow-tty1
      ''} %I";

      programs.hyprland = {
        enable = true;
        package = hyprland.packages.${pkgs.stdenv.hostPlatform.system}.hyprland;
        portalPackage = hyprland.packages.${pkgs.stdenv.hostPlatform.system}.xdg-desktop-portal-hyprland;
      };

      home-manager.users.${user} = {osConfig, ...}: {
        # Replace only HM's direct dbus reference. Inherited packages retain
        # their original dependencies; neither Hyprland nor D-Bus is rebuilt.
        _module.args.pkgs = lib.mkForce (pkgs // {dbus = delayedDbus;});
        imports = [../modules/programs/hyprland/session.nix];
        home.stateVersion = "25.05";
        programs.bash.enable = true;
        programs.bash.profileExtra = lib.mkBefore ''
          export PATH="${delayedSystemctl}/bin:$PATH"
        '';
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

      with subtest("tty2 is a usable rescue shell without any compositor"):
          machine.send_key("ctrl-alt-f2")
          machine.wait_until_tty_matches("2", "${user}@machine")
          machine.send_chars("touch /tmp/tty2-shell-works\n")
          machine.wait_until_succeeds("test -e /tmp/tty2-shell-works")
          machine.fail(hyprland)
          machine.fail("pgrep -u ${user} -x start-hyprland")
          machine.fail("systemctl --user -M ${user}@ is-active graphical-session.target")
          machine.succeed("systemctl stop getty@tty2.service")
          machine.succeed("loginctl terminate-user ${user}")
          machine.wait_until_fails("systemctl is-active user@1000.service")

      machine.succeed("touch /run/allow-tty1; systemctl start getty@tty1.service")
      machine.send_key("ctrl-alt-f1")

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
                  "test -e /run/user/1000/hm-import-waiting && "
                  "test -e /run/user/1000/compositor-import-waiting",
                  timeout=timedelta(seconds=20),
              )
              # Native startup wins the race and skips hypridle. HM's default
              # restart must recover it once the ordered import is released.
              machine.wait_until_succeeds(
                  "systemctl --user -M ${user}@ is-active hyprland-session.target graphical-session.target",
                  timeout=timedelta(seconds=20),
              )
              machine.wait_until_succeeds(
                  "test \"$(systemctl --user -M ${user}@ show -P ConditionResult hypridle.service)\" = no",
                  timeout=timedelta(seconds=20),
              )
              machine.fail("systemctl --user -M ${user}@ is-active hypridle.service")
              machine.succeed("touch /run/user/1000/hm-import-release")
              machine.wait_until_succeeds(
                  "systemctl --user -M ${user}@ is-active hyprland-session.target graphical-session.target",
                  timeout=timedelta(seconds=60),
              )
              path = user_systemctl("show -P FragmentPath hyprland-session.target").strip()
              assert path == "/home/${user}/.config/systemd/user/hyprland-session.target", path
              machine.wait_until_succeeds(
                  "systemctl --user -M ${user}@ is-active hypridle.service",
                  timeout=timedelta(seconds=30),
              )
              # The ordered HM import alone is sufficient.
              machine.succeed("test ! -e /run/user/1000/compositor-import-release")
              environment = user_systemctl("show-environment")
              assert "WAYLAND_DISPLAY=" in environment, environment
              assert "/home/${user}/.local/bin" in environment, environment
              pid = user_systemctl("show -P MainPID hypridle.service").strip()
              process_env = machine.succeed(f"tr '\\0' '\\n' < /proc/{pid}/environ")
              assert "WAYLAND_DISPLAY=" in process_env, process_env
              machine.succeed("touch /run/user/1000/compositor-import-release")

          if n == ${toString sessions}:
              with subtest("tty2 does not start a second compositor"):
                  machine.succeed("systemctl start getty@tty2.service")
                  machine.send_key("ctrl-alt-f2")
                  machine.wait_until_tty_matches("2", "${user}@machine")
                  machine.send_chars("touch /tmp/tty2-live-session\n")
                  machine.wait_until_succeeds("test -e /tmp/tty2-live-session")
                  assert machine.succeed(f"{hyprland} | wc -l").strip() == "1"
                  assert machine.succeed("pgrep -c -u ${user} -x start-hyprland").strip() == "1"
                  machine.succeed("systemctl stop getty@tty2.service")
                  machine.send_key("ctrl-alt-f1")

          with subtest(f"session {n}: quitting Hyprland stops graphical-session.target"):
              # Prevent autologin from racing the shutdown assertions.
              machine.succeed("rm /run/allow-tty1")
              stops_before_exit = manager_log("Stopped target Current graphical user session")
              machine.succeed(f"kill -TERM $({hyprland})")
              machine.wait_until_succeeds(
                  "[ $(journalctl -b -o cat _PID=$(systemctl show -P MainPID user@1000.service)"
                  f" | grep -c '^Stopped target Current graphical user session') -gt {stops_before_exit} ]",
                  timeout=timedelta(seconds=60),
              )
              machine.wait_until_fails(
                  "systemctl --user -M ${user}@ is-active graphical-session.target hypridle.service",
                  timeout=timedelta(seconds=60),
              )
              # Then end the login outright, for a fresh user manager next time
              # (see the top of this file).
              machine.succeed("loginctl terminate-user ${user}")
              machine.wait_until_fails("pgrep -u ${user} -x start-hyprland", timeout=timedelta(seconds=60))
              machine.wait_until_fails("systemctl is-active user@1000.service", timeout=timedelta(seconds=60))
              if n < ${toString sessions}:
                  machine.succeed("touch /run/allow-tty1; systemctl start getty@tty1.service")

      with subtest("tty2 remains a shell after the graphical session"):
          machine.succeed("systemctl start getty@tty2.service")
          machine.send_key("ctrl-alt-f2")
          machine.wait_until_tty_matches("2", "${user}@machine")
          machine.fail(hyprland)
          machine.fail("pgrep -u ${user} -x start-hyprland")
    '';
  }
