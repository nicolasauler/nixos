# What desktop and precision share beyond nixpkgs' defaults: hardening and
# current protocols that NixOS leaves off for reasons that don't apply to a
# single-user workstation. Each setting says why it is here.
_: {
  # The boot menu's editor lets anyone at the keyboard boot with init=/bin/sh, a
  # root shell; systemd-boot's own option text recommends turning it off.
  # Recovery is an older generation from the menu, or a live USB.
  boot.loader.systemd-boot.editor = false;

  # sudo-rs: a memory-safe sudo, Ubuntu's default since 25.10. nh and
  # `nixos-rebuild --sudo` call plain sudo, and NixOS gives it the same env_keep
  # as sudo. Only wheel may even execute it. nixpkgs' nixosTests.sudo-rs covers
  # exactly this setup (password, wrong password, execWheelOnly).
  security.sudo-rs = {
    enable = true;
    execWheelOnly = true;
  };

  # Authenticated time: chrony with NTS (RFC 8915), so a hostile network can't
  # move the clock that certificate checks and TOTP codes depend on; timesyncd
  # only speaks plain SNTP. NTP.br's servers are the nearest with NTS, then
  # Cloudflare's and Netnod's. NTS makes every server authenticated, with no
  # plain fallback: on a network that blocks TCP 4460 (NTS key exchange) the
  # clock keeps time from chrony's drift file until the next network.
  services.chrony = {
    enable = true;
    enableNTS = true;
    servers = [
      "a.st1.ntp.br"
      "b.st1.ntp.br"
      "c.st1.ntp.br"
      "d.st1.ntp.br"
      "time.cloudflare.com"
      "nts.netnod.se"
    ];
  };

  # Firmware from LVFS, where Dell publishes BIOS updates. This only refreshes
  # the metadata: `fwupdmgr update` applies an update, and `fwupdmgr security`
  # reports the platform's security state.
  services.fwupd.enable = true;

  # Deduplicate the store on a schedule rather than during every build, and
  # delete build logs older than 30 days.
  nix.optimise.automatic = true;
  nix.buildLogRetention = "30d";

  # KSPP recommendations that NixOS doesn't already apply: no autoloading of TTY
  # line disciplines by unprivileged users, no opening of FIFOs and regular files
  # owned by someone else in sticky world- or group-writable directories, and no
  # ICMP redirects. protectKernelImage forbids kexec and hibernation, neither of
  # which these machines use.
  boot.kernel.sysctl = {
    "dev.tty.ldisc_autoload" = 0;
    "fs.protected_fifos" = 2;
    "fs.protected_regular" = 2;
    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.default.accept_redirects" = 0;
    "net.ipv4.conf.all.secure_redirects" = 0;
    "net.ipv4.conf.default.secure_redirects" = 0;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.default.accept_redirects" = 0;
  };
  security.protectKernelImage = true;
}
