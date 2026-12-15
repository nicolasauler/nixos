# The freedesktop Secret Service (org.freedesktop.secrets), for libsecret clients
# such as `secret-tool`: oo7, which Fedora 45 made the default in place of
# gnome-keyring. Secrets live in ~/.local/share/keyrings/v1/login.keyring,
# encrypted with the login password. The tty login unlocks it through PAM, and
# `passwd` re-encrypts it with the new password. It brings no SSH agent.
#
# Like every Secret Service, it trusts each program running as you: while the
# keyring is unlocked, any of them can read every secret and rewrite the keyring
# file. What this module guarantees is that nothing you are asked, in a dialog
# or by oo7-cli, can leave the keyring in the clear or on another password: only
# the login sets the password of a new login keyring.
#
# tests/secret-service.nix proves this. Its control node shows why the PAM
# change below is needed.
{
  lib,
  pkgs,
  ...
}: let
  # oo7 0.7.3 accepts any password for a keyring that holds nothing yet, and an
  # empty answer to any of its prompts makes it store in the clear. This daemon
  # refuses both: a prompt can't unlock a keyring without a secret or one that
  # holds nothing yet, and can't create or re-encrypt one in the clear. A
  # password change needs the keyring open and holding something, and a
  # cancelled unlock prompt is not handed out again.
  daemon = pkgs.oo7-server.overrideAttrs (old: {
    patches = (old.patches or []) ++ [./oo7-prompt-refusals.patch];
  });
in {
  services.oo7.enable = true;
  security.wrappers.oo7-daemon.source = lib.mkForce "${daemon}/libexec/oo7-daemon";

  # At start, oo7 migrates gnome-keyring's keyrings (any *.keyring, hidden ones
  # included) from the data directory's keyrings/, and one that gnome-keyring
  # kept for an empty password it migrates in the clear. Refuse to start while
  # any is there; oo7's own are in keyrings/v1. The directory is oo7's choice:
  # XDG_DATA_HOME if absolute, else ~/.local/share.
  systemd.user.services.oo7-daemon.serviceConfig.ExecStartPre = "${pkgs.writeShellScript "oo7-no-legacy-keyrings" ''
    data="''${XDG_DATA_HOME:-}"
    case "$data" in
      /*) ;;
      *) data="$HOME/.local/share" ;;
    esac
    found=$(${pkgs.findutils}/bin/find "$data/keyrings" -maxdepth 1 -name '*.keyring' -print -quit 2>/dev/null || true)
    if [ -n "$found" ]; then
      echo "Not starting: oo7 would migrate $found, in the clear if it has no password. Move it out of that folder first." >&2
      exit 1
    fi
  ''}";

  # nixpkgs' module hooks oo7 into `login` only; its master adds `passwd` too.
  # NixOS's password stacks stop at pam_unix (`sufficient`) once the change
  # succeeds, so pam_oo7 after it never runs. `requisite` lets it run after a
  # successful change, and stops the stack when pam_unix fails, so the keyring
  # never moves to a password the account didn't get. `login` changes expired
  # passwords.
  security.pam.services = {
    login = {
      # PAM never hands oo7 an empty password to encrypt with.
      allowNullPassword = lib.mkForce false;
      rules.password.unix.control = lib.mkForce "requisite";
    };
    passwd = {
      oo7.enable = true;
      rules.password.unix.control = lib.mkForce "requisite";
    };
  };

  # In a graphical session oo7 asks through org.gnome.keyring.SystemPrompter,
  # which gcr provides outside GNOME. Without it, such a client waits forever.
  # With the refusals above, its dialog only opens a keyring with that keyring's
  # own password.
  services.dbus.packages = [pkgs.gcr_3];
}
