# Behavioural proof of modules/system/secret-service.nix:
#
# - An old gnome-keyring file keeps oo7 from starting, so it is never migrated
#   without a password.
# - Before the first login, nothing creates or unlocks the keyring.
# - A prompt can't give a keyring that holds nothing yet a password, empty or
#   not, and can't re-encrypt one in the clear.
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
# login's unlock. Prompts are answered on the tty, where oo7 asks through
# oo7-cli's own terminal prompt; the daemon's log shows each refusal.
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
  keyrings = "/home/${user}/.local/share/keyrings";
  keyring = "${keyrings}/v1/login.keyring";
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


      def collection(m, prop, check=True):
          command = as_user(
              "busctl --user get-property org.freedesktop.secrets "
              f"/org/freedesktop/secrets/collection/login org.freedesktop.Secret.Collection {prop}"
          )
          if check:
              return m.succeed(command).strip()
          # While the daemon may still be starting: no answer yet is not a failure.
          status, out = m.execute(command)
          return out.strip() if status == 0 else None


      def login(m, password):
          m.wait_until_tty_matches("1", "login: ", timeout=60)
          m.send_chars("${user}\n")
          m.wait_until_tty_matches("1", "Password: ", timeout=60)
          m.send_chars(password + "\n")
          m.wait_until_succeeds("loginctl show-user ${user} -p State --value | grep -x active", timeout=60)


      def blank_console(m):
          # So that the next wait for a prompt matches a new one, not an old one.
          m.succeed("printf '\\033c' > /dev/tty1")


      def logout(m):
          blank_console(m)
          m.succeed("loginctl terminate-user ${user}")
          # Until logind has also removed the runtime directory: a manager
          # started before that fails.
          m.wait_until_fails("loginctl show-user ${user}", timeout=60)


      def manager_without_login(m):
          m.succeed("systemctl start user@1000.service")
          m.wait_until_succeeds("systemctl --user -M ${user}@ is-active oo7-daemon.service", timeout=60)


      def stop_manager(m):
          m.succeed("systemctl stop user@1000.service")
          m.wait_until_fails("loginctl show-user ${user}", timeout=60)


      def prompts(m, text, n):
          retry(lambda _: m.get_tty_text("1").count(text) >= n, timeout_seconds=60)


      def logged(m, text):
          m.wait_until_succeeds(f"journalctl -b --grep '{text}' >/dev/null", timeout=60)


      def passwd(m, old, new):
          m.send_chars("passwd\n")
          m.wait_until_tty_matches("1", "Current password: ", timeout=60)
          m.send_chars(old + "\n")
          m.wait_until_tty_matches("1", "New password: ", timeout=60)
          m.send_chars(new + "\n")
          m.wait_until_tty_matches("1", "Retype new password: ", timeout=60)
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
          assert status == 1 and "${secret}" not in out, f"lookup on a locked keyring: {status}, {out!r}"


      def in_the_clear(m):
          status, _ = m.execute("grep -qF ${secret} ${keyring}")
          assert status in (0, 1), f"grep on the keyring file returned {status}"
          return status == 0


      start_all()
      machine.wait_for_unit("multi-user.target")
      stock.wait_for_unit("multi-user.target")

      with subtest("an old gnome-keyring file, even hidden behind a symlinked folder, keeps oo7 from starting"):
          # As the user: oo7 creates keyrings/v1 in that folder later.
          machine.succeed(
              "setpriv --reuid=${user} --regid=users --clear-groups sh -c '"
              "install -D -m 600 ${pkgs.oo7.src}/client/fixtures/plain.keyring /home/${user}/elsewhere/.old.keyring"
              " && mkdir -p $(dirname ${keyrings}) && ln -s /home/${user}/elsewhere ${keyrings}'"
          )
          machine.succeed("systemctl start user@1000.service")
          machine.wait_until_succeeds("systemctl --user -M ${user}@ is-failed oo7-daemon.service", timeout=60)
          logged(machine, "Not starting: oo7 would migrate")
          machine.succeed("test ! -e /home/${user}/elsewhere/v1")
          machine.succeed("rm -r ${keyrings} /home/${user}/elsewhere")
          machine.succeed("systemctl --user -M ${user}@ reset-failed oo7-daemon.service")
          stop_manager(machine)

      with subtest("before the first login, nothing creates or unlocks the keyring"):
          manager_without_login(machine)
          assert collection(machine, "Locked") == "b true", "a keyring is unlocked without a login"
          status, _ = machine.execute(f"printf %s ${secret} | {as_user(store)}")
          assert status == 1, f"a store without a login returned {status}"
          machine.succeed("test ! -e ${keyring}")
          stop_manager(machine)

      with subtest("a prompt can't give a keyring that holds nothing yet a password"):
          login(machine, "${first}")
          retry(lambda _: collection(machine, "Locked", check=False) == "b false", timeout_seconds=60)
          # Open but empty: a password change would give it any password.
          machine.send_chars("oo7-cli change-secret\n")
          logged(machine, "Refusing to change the password of Login: it holds nothing yet")
          # A daemon that starts without the login's password: the login keyring
          # holds nothing yet, so any password would open it.
          machine.succeed("systemctl --user -M ${user}@ restart oo7-daemon.service")
          machine.send_chars("oo7-cli change-secret\n")
          logged(machine, "Refusing to change the password of Login while it is locked")
          blank_console(machine)
          machine.send_chars("oo7-cli unlock\n")
          prompts(machine, "but it is locked: ", 1)
          machine.send_chars("\n")
          prompts(machine, "but it is locked: ", 2)
          machine.send_chars("not-the-login-password\n")
          prompts(machine, "but it is locked: ", 3)
          machine.send_key("ctrl-c")
          logged(machine, "Refusing to unlock Login without a secret")
          logged(machine, "Refusing to unlock the empty keyring Login from a prompt")
          assert collection(machine, "Locked") == "b true", "a prompt unlocked an empty keyring"
          machine.succeed("test ! -e ${keyring}")
          logout(machine)

      with subtest("a tty login unlocks the keyring: a client stores and reads back"):
          login(machine, "${first}")
          store_secret(machine)
          reads_secret(machine)

      with subtest("the keyring file never holds the secret in the clear"):
          machine.wait_until_succeeds("test -s ${keyring}", timeout=60)
          assert not in_the_clear(machine), "the keyring file holds the secret in the clear"

      with subtest("a prompt can't re-encrypt the keyring in the clear"):
          blank_console(machine)
          machine.send_chars("oo7-cli change-secret\n")
          machine.wait_until_tty_matches("1", "for it\\.: ", timeout=60)
          machine.send_chars("\n")
          logged(machine, "Refusing to store a keyring in the clear")
          machine.wait_until_fails("pgrep -x oo7-cli", timeout=60)
          assert not in_the_clear(machine), "the keyring file holds the secret in the clear"

      with subtest("it starts no SSH agent of its own"):
          machine.fail("systemctl --user -M ${user}@ show-environment | grep -q '^SSH_AUTH_SOCK='")
          machine.fail("systemctl --user -M ${user}@ cat gcr-ssh-agent.socket")

      with subtest("without a login, the keyring stays locked"):
          logout(machine)
          manager_without_login(machine)
          locked_with_items(machine)
          stop_manager(machine)

      with subtest("a fresh login unlocks it again, on the same password"):
          login(machine, "${first}")
          reads_secret(machine)

      with subtest("a passwd that fails late leaves the keyring on the old password"):
          # pam_unix checks the old password and accepts the new one, then
          # cannot replace /etc/shadow.
          machine.succeed("chattr +i /etc/shadow")
          passwd(machine, "${first}", "${second}")
          machine.wait_until_tty_matches("1", "password unchanged", timeout=60)
          machine.succeed("chattr -i /etc/shadow")
          logout(machine)
          login(machine, "${first}")
          reads_secret(machine)

      with subtest("after passwd, the new password unlocks it"):
          passwd(machine, "${first}", "${second}")
          machine.wait_until_tty_matches("1", "password updated successfully", timeout=60)
          logout(machine)
          login(machine, "${second}")
          reads_secret(machine)

      with subtest("control: without the PAM change, passwd leaves the keyring behind"):
          login(stock, "${first}")
          store_secret(stock)
          reads_secret(stock)
          passwd(stock, "${first}", "${second}")
          stock.wait_until_tty_matches("1", "password updated successfully", timeout=60)
          logout(stock)
          login(stock, "${second}")
          stock.wait_until_succeeds("systemctl --user -M ${user}@ is-active oo7-daemon.service", timeout=60)
          locked_with_items(stock)

      with subtest("control: the README's recovery moves the keyring to the new password"):
          # A tty session, so oo7 asks through oo7-cli's own terminal prompt.
          stock.send_chars("oo7-cli unlock\n")
          stock.wait_until_tty_matches("1", "but it is locked: ", timeout=60)
          stock.send_chars("${first}\n")
          reads_secret(stock)
          stock.wait_until_fails("pgrep -x oo7-cli", timeout=60)
          stock.send_chars("oo7-cli change-secret\n")
          stock.wait_until_tty_matches("1", "for it\\.: ", timeout=60)
          stock.send_chars("${second}\n")
          stock.wait_until_fails("pgrep -x oo7-cli", timeout=60)
          logout(stock)
          login(stock, "${second}")
          reads_secret(stock)
    '';
  }
