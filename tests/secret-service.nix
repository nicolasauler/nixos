# Behavioural proof of modules/system/secret-service.nix:
#
# - Before the first login, nothing creates or unlocks the keyring.
# - A password login on a tty unlocks the Secret Service with no prompt, and a
#   libsecret client stores a secret and reads it back.
# - The keyring file never holds that secret in the clear.
# - Without a login the keyring stays locked; a fresh login unlocks it again.
# - A `passwd` that fails after checking the old password leaves the keyring on
#   it; after a successful `passwd`, the new password unlocks it.
# - It starts no SSH agent of its own (Home Manager's agent is not in this VM).
#
# Clients run as the user but outside any login session. A locked keyring makes
# them fail instead of asking, so a client's success can only come from the
# login's unlock.
#
# The control node has nixpkgs' module with oo7 hooked into `passwd` as nixpkgs
# master does it, without the module's PAM change: there the new password no
# longer unlocks the keyring, which keeps its items under the old one. The
# README's recovery then moves it to the new password. When the subtest fails at
# "still locked", NixOS has fixed its password stack, and the change can go.
#
# The passwords are this test's own throwaway fixtures, not credentials, so the
# test is safe for the public CI job.
{pkgs, ...}: let
  user = "alice";
  first = "vexa-Lomu-7311";
  second = "kipo-Wane-5820";
  secret = "nixos-check-4d1e9b";
  keyring = "/home/${user}/.local/share/keyrings/v1/login.keyring";
  base = {pkgs, ...}: {
    users.users.${user} = {
      isNormalUser = true;
      initialPassword = first;
    };
    environment.systemPackages = [pkgs.libsecret];
  };
in
  pkgs.testers.runNixOSTest {
    name = "secret-service";

    nodes.machine = {
      imports = [base ../modules/system/secret-service.nix];
    };

    nodes.stock = {
      imports = [base];
      services.oo7.enable = true;
      security.pam.services.passwd.oo7.enable = true;
    };

    testScript = ''
      def as_user(command):
          return (
              "timeout 30 setpriv --reuid=${user} --regid=users --clear-groups "
              "env DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus " + command
          )


      store = "secret-tool store --label=check service nixos-check account check"
      lookup = as_user("secret-tool lookup service nixos-check account check")


      def collection(m, prop):
          return m.succeed(as_user(
              "busctl --user get-property org.freedesktop.secrets "
              f"/org/freedesktop/secrets/collection/login org.freedesktop.Secret.Collection {prop}"
          )).strip()


      def login(m, password):
          m.wait_until_tty_matches("1", "login: ")
          m.send_chars("${user}\n")
          m.wait_until_tty_matches("1", "Password: ")
          m.send_chars(password + "\n")
          m.wait_until_succeeds("loginctl show-user ${user} -p State --value | grep -x active")


      def logout(m):
          # Blank the console first, so that the next login waits for getty's
          # new prompt instead of matching the old one.
          m.succeed("printf '\\033c' > /dev/tty1")
          m.succeed("loginctl terminate-user ${user}")
          # Until logind has also removed the runtime directory: a manager
          # started before that fails.
          m.wait_until_fails("loginctl show-user ${user}")


      def change_password(m, old, new):
          m.send_chars("passwd\n")
          m.wait_until_tty_matches("1", "Current password: ")
          m.send_chars(old + "\n")
          m.wait_until_tty_matches("1", "New password: ")
          m.send_chars(new + "\n")
          m.wait_until_tty_matches("1", "Retype new password: ")
          m.send_chars(new + "\n")


      def store_secret(m):
          # The unlock reaches the daemon just after the login, so retry the store.
          m.wait_until_succeeds(f"printf %s ${secret} | {as_user(store)}", timeout=60)


      def reads_secret(m):
          m.wait_until_succeeds(lookup, timeout=60)
          out = m.succeed(lookup)
          assert out == "${secret}", f"lookup returned {out!r}"


      def locked_with_items(m):
          assert collection(m, "Locked") == "b true", "the login keyring is not locked"
          items = collection(m, "Items")
          assert items.startswith("ao 1 "), f"the keyring lost its item: {items}"
          status, out = m.execute(lookup)
          assert status != 0 and "${secret}" not in out, f"lookup on a locked keyring: {status}, {out!r}"


      start_all()
      machine.wait_for_unit("multi-user.target")
      stock.wait_for_unit("multi-user.target")

      with subtest("before the first login, nothing creates or unlocks the keyring"):
          manager_without_login(machine)
          assert collection(machine, "Locked") == "b true", "a keyring is unlocked without a login"
          status, _ = machine.execute(f"printf %s ${secret} | {as_user(store)}")
          assert status != 0, "a store succeeded without a login"
          machine.succeed("test ! -e ${keyring}")
          stop_manager(machine)

      with subtest("a tty login unlocks the keyring: a client stores and reads back"):
          login(machine, "${first}")
          store_secret(machine)
          reads_secret(machine)

      with subtest("the keyring file never holds the secret in the clear"):
          machine.wait_until_succeeds("test -s ${keyrings}/v1/login.keyring")
          machine.fail("grep -rqF ${secret} ${keyrings}")

      with subtest("it starts no SSH agent of its own"):
          machine.fail("systemctl --user -M ${user}@ show-environment | grep -q '^SSH_AUTH_SOCK='")
          machine.fail("systemctl --user -M ${user}@ cat gcr-ssh-agent.socket")

      with subtest("without a login, the keyring stays locked"):
          logout(machine)
          manager_without_login(machine)
          locked_with_items(machine)
          stop_manager(machine)

      with subtest("a fresh login unlocks it again"):
          login(machine, "${first}")
          reads_secret(machine)

      with subtest("after passwd, the new password unlocks it"):
          change_password(machine, "${first}", "${second}")
          logout(machine)
          login(machine, "${second}")
          reads_secret(machine)

      with subtest("control: without the PAM change, passwd leaves the keyring behind"):
          login(stock, "${first}")
          store_secret(stock)
          change_password(stock, "${first}", "${second}")
          logout(stock)
          login(stock, "${second}")
          stock.wait_until_succeeds("systemctl --user -M ${user}@ is-active oo7-daemon.service")
          locked(stock)
    '';
  }
