# The freedesktop Secret Service (org.freedesktop.secrets), for libsecret clients
# such as `secret-tool`: oo7, which Fedora 45 made the default on every desktop in
# place of gnome-keyring. Secrets live in ~/.local/share/keyrings/v1/login.keyring,
# encrypted with the login password. The tty login unlocks it through PAM, and
# `passwd` re-encrypts it with the new password. It brings no SSH agent, so Home
# Manager's ssh-agent keeps SSH_AUTH_SOCK.
#
# tests/secret-service.nix proves all of this. Its control node shows why the
# `passwd` fix below is needed.
{
  lib,
  pkgs,
  ...
}: {
  services.oo7.enable = true;

  # nixpkgs' module only hooks oo7 into `login`; its master adds `passwd` too. Even
  # then, NixOS's password stack stops at pam_unix (`sufficient`) once the change
  # succeeds, so pam_oo7 after it never runs. With `required` it runs after every
  # successful change. When pam_unix rejects the new password it clears it, so
  # oo7 sees no change.
  security.pam.services.passwd = {
    oo7.enable = true;
    rules.password.unix.control = lib.mkForce "required";
  };

  # In a graphical session, oo7's unlock and new-keyring prompts go to
  # org.gnome.keyring.SystemPrompter. GNOME Shell provides it; under Hyprland,
  # gcr's prompter does.
  services.dbus.packages = [pkgs.gcr_3];
}
