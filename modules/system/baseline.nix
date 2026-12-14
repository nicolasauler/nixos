# What desktop and precision share beyond nixpkgs' defaults: hardening and
# current protocols that NixOS leaves off for reasons that don't apply to a
# single-user workstation. Each setting says why it is here.
_: {
  # The boot menu's editor lets anyone at the keyboard boot with init=/bin/sh, a
  # root shell; systemd-boot's own option text recommends turning it off.
  # Recovery is an older generation from the menu, or a live USB.
  boot.loader.systemd-boot.editor = false;

  # Automatic boot assessment: a new generation gets three tries to reach
  # boot-complete.target, which nothing here delays past basic.target; after
  # three boots that don't, the menu skips it for the newest entry that still has
  # tries left or once booted. A boot that gets that far counts as good, even
  # with failed units, so this catches kernel and initrd breakage, not a session
  # that fails later.
  boot.loader.systemd-boot.bootCounting.enable = true;

  # sudo-rs: a memory-safe sudo, Ubuntu's default since 25.10. nh and
  # `nixos-rebuild --sudo` call plain sudo, and NixOS gives it the same env_keep
  # as sudo. Only wheel may even execute it. Differences from sudo: the password
  # prompt shows asterisks, and su is sudo-rs's su (the NixOS module's default).
  # sudo-rs caches a password for 15 minutes; this keeps sudo's 5. nixpkgs'
  # nixosTests.sudo-rs covers this setup (password, wrong password,
  # execWheelOnly).
  security.sudo-rs = {
    enable = true;
    execWheelOnly = true;
    extraConfig = "Defaults timestamp_timeout=5";
  };

  # Authenticated time: chrony with NTS (RFC 8915), so a hostile network can't
  # move the clock that certificate checks and TOTP codes depend on; timesyncd
  # only speaks plain SNTP. The servers are NTP.br's recommended NTS list, then
  # the two extras its guide names (ntp.br/guia/linux). NTS makes every server
  # authenticated, with no plain fallback: on a network that blocks TCP 4460
  # (NTS key exchange) the clock runs on its drift file and cached NTS cookies
  # until the next network.
  services.chrony = {
    enable = true;
    enableNTS = true;
    servers = [
      "a.st1.ntp.br"
      "b.st1.ntp.br"
      "c.st1.ntp.br"
      "d.st1.ntp.br"
      "e.st1.ntp.br"
      "gps.nu.ntp.br"
      "gps.jd.ntp.br"
      "gps.ce.ntp.br"
      "time.cloudflare.com"
      "nts.netnod.se"
    ];
  };

  # Firmware from LVFS, where Dell publishes BIOS updates. Nothing installs on
  # its own: the timer only refreshes the metadata, and an update happens when a
  # fwupd client asks for one (`fwupdmgr update`). `fwupdmgr security` reports
  # the platform's security state.
  services.fwupd.enable = true;

  # Deduplicate the store on a schedule rather than during every build, and
  # delete build logs older than 30 days.
  nix.optimise.automatic = true;
  nix.buildLogRetention = "30d";

  # KSPP recommendations that NixOS doesn't already apply: no autoloading of TTY
  # line disciplines by unprivileged users, no opening of FIFOs and regular files
  # owned by someone else in sticky world- or group-writable directories, and no
  # ICMP redirects. The redirect keys are globs, so they reach every interface,
  # existing ones included (`default` alone only covers interfaces created
  # later), and systemd applies them to each new interface as it appears.
  # protectKernelImage forbids kexec and hibernation, neither of which these
  # machines use.
  boot.kernel.sysctl = {
    "dev.tty.ldisc_autoload" = 0;
    "fs.protected_fifos" = 2;
    "fs.protected_regular" = 2;
    "net.ipv4.conf.*.accept_redirects" = 0;
    "net.ipv4.conf.*.secure_redirects" = 0;
    "net.ipv6.conf.*.accept_redirects" = 0;
  };
  security.protectKernelImage = true;
}
