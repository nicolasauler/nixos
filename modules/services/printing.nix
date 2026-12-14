# Printing that runs only while something prints, to network printers that are
# found rather than configured.
#
# "On demand" takes three settings, and only the first is a nixpkgs default:
#   - startWhenNeeded (default true) socket-activates cupsd. From boot, systemd
#     alone holds /run/cups/cups.sock and localhost:631, and the first client
#     starts the daemon.
#   - webInterface = false is what lets it stop again. Under systemd, cupsd
#     arms its idle exit only while the web interface is off (cups 2.4,
#     scheduler/main.c: `!WebInterface` in the IdleExitTimeout condition), so
#     with the default it stays up from its first client until shutdown.
#   - PreserveJobFiles No, because a kept job file is a scheduled wake-up. Its
#     expiry (a day, by default) becomes JobHistoryUpdate (scheduler/job.c), so
#     select_timeout never reports "nothing to do", and the idle exit can't arm
#     for a day after each print.
# With all three, cupsd exits about a minute after its last client or job
# (IdleExitTimeout is 60 s; the test measures 70-77 s after a job completes), and
# the socket brings it back on the next one.
#
# cups-browsed stays off although its default follows services.avahi.enable.
# It is a boot-time client of cupsd, so it starts the daemon at boot (the test
# measures cupsd starting a second after it). Its CVE-2024-47176 listener,
# UDP 631, is not open by default in the 2.1.1 packaged here (measured), so
# that is no longer the reason.
#
# Discovery: Avahi finds printers that speak IPP Everywhere / AirPrint (most
# printers since ~2013), and CUPS drives them with no vendor driver, as temporary
# queues (`lpstat -e`, then `lp -d NAME file`), with no cups-browsed involved.
# nssmdns4 is what lets cupsd resolve a printer's .local name (nixpkgs#395253).
# Avahi has to be the host's only mDNS stack. systemd-resolved is a full mDNS
# responder and resolver by default (on precision, `resolvectl mdns` says yes
# globally and on every LAN link), and with both on UDP 5353 avahi-daemon logs
# "Detected another IPv4 mDNS stack running on this host. This makes mDNS
# unreliable": a unicast reply reaches only one of them. CUPS browses through
# libavahi-client, so resolved's mDNS goes off, and Avahi publishes this host's
# address so its .local name keeps answering.
#
# Discovery is off unless `local.printing.discovery.enable`. Avahi is then the one
# always-on piece, answering and listening on UDP 5353 on whatever LAN the laptop
# is on, so a network that is not yours can announce a printer of its own. Without
# it, nothing here speaks mDNS (resolved's stays off too) and CUPS still prints to
# a queue made with an explicit URI. flake.nix's `<host>-printing` outputs turn it
# on for one session: `nh os test -H precision-printing`.
#
# tests/printing-on-demand.nix proves all of this in a VM, with the three
# on-demand settings back at their defaults as the control.
#
# There is no web interface, so administer from the CLI; wheel may (SystemGroup).
# `lpadmin -p NAME -E -v URI -m everywhere` makes a permanent queue. A USB-only
# printer may need services.ipp-usb.enable or a package in
# services.printing.drivers.
{
  config,
  lib,
  pkgs,
  ...
}: let
  # cups 2.4.20 regressed twice where this module needs it. Both fixes are in the
  # daemon's package alone (programs linking libcups are unaffected):
  #   - every temporary queue got the device URI "://", so printing to a
  #     discovered printer failed with "Bad device URI" (OpenPrinting/cups#1751);
  #     upstream's fix is 67dcee9f and e11ff1a9 on the 2.4.x branch.
  #   - the ipp backend reports a job the printer turned away as busy as done, so
  #     cupsd completes it unprinted; ./cups-ipp-backend-retry.patch restores
  #     2.4.19's retry, which upstream still lacks.
  # tests/printing-on-demand.nix fails on each. Any other version fails
  # evaluation until someone checks which of the two it still needs.
  cups =
    if pkgs.cups.version == "2.4.20"
    then
      pkgs.cups.overrideAttrs (old: {
        patches =
          (old.patches or [])
          ++ [
            (pkgs.fetchpatch {
              url = "https://github.com/OpenPrinting/cups/commit/67dcee9f60a2a1410993510ab00c7203af5c5804.patch";
              excludes = ["CHANGES.md"];
              hash = "sha256-QPJbghN7RB4emb3EOt+jK3qv21gVcbog4LtvAVbL46I=";
            })
            (pkgs.fetchpatch {
              url = "https://github.com/OpenPrinting/cups/commit/e11ff1a9e8c6ec71edbaac5d5e5590d11aff64ef.patch";
              hash = "sha256-MJKUZsQDYI+6PRRc+Nsods2UH41fRx5FYIL6GVVB8ic=";
            })
            ./cups-ipp-backend-retry.patch
          ];
      })
    else throw "cups ${pkgs.cups.version}: check whether it has OpenPrinting/cups 67dcee9f and e11ff1a9 (Issue #1751: temporary queues get the device URI \"://\") and whether its backend/ipp.c still exits with CUPS_BACKEND_OK after a busy printer (modules/services/cups-ipp-backend-retry.patch); keep only the patches it still needs in modules/services/printing.nix, and tests/printing-on-demand.nix must pass";
in {
  options.local.printing.discovery.enable = lib.mkEnableOption "finding network printers by mDNS (Avahi on UDP 5353)";

  config = {
    services.printing = {
      enable = true;
      package = cups;
      webInterface = false;
      extraConf = ''
        PreserveJobFiles No
      '';
      browsed.enable = false;
    };
    services.avahi = lib.mkIf config.local.printing.discovery.enable {
      enable = true;
      nssmdns4 = true; # resolve the printers' .local names
      openFirewall = true; # mDNS discovery, UDP 5353 (also the default)
      # answer for this host's own .local name, as resolved did before
      settings.publish = {
        disable-publishing = false;
        publish-addresses = true;
      };
    };
    # one mDNS stack (see Discovery above), and none while discovery is off;
    # inert on a host without resolved
    services.resolved.settings.Resolve.MulticastDNS = false;
  };
}
