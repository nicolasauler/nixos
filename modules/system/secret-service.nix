# The freedesktop Secret Service (org.freedesktop.secrets), for libsecret clients
# such as `secret-tool`: oo7, which Fedora 45 made the default on every desktop in
# place of gnome-keyring. Secrets live in ~/.local/share/keyrings/v1/login.keyring,
# encrypted with the login password. The tty login unlocks it through PAM, and
# `passwd` re-encrypts it with the new password. It brings no SSH agent.
#
# Nothing else unlocks it: no unlock dialog is installed. oo7 accepts any password
# for a keyring that holds nothing yet, and an empty answer makes it store in the
# clear, so one dialog answered with Enter could leave the keyring unencrypted.
# While it is locked, programs get an error instead of a dialog; logging in again
# unlocks it.
#
# tests/secret-service.nix proves this. Its control node shows why the PAM
# change below is needed.
{lib, ...}: {
  services.oo7.enable = true;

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
}
