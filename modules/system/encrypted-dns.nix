# DNS over TLS for a machine that stays on known networks (desktop): the system's
# lookups, and its containers' unless one names its own DNS server, go encrypted
# to Quad9, so nothing between here and Quad9 can read or forge them.
# tests/encrypted-dns.nix shows the containers' half.
#
# What it costs: names only the LAN knows (the router's own) don't resolve, and
# a network that blocks TCP 853 has no DNS; there is no plain fallback. Tailscale's
# names still resolve: tailscaled gives resolved its own server for them on
# tailscale0, inside the tunnel, with TLS off on that link.
{
  lib,
  pkgs,
  ...
}: let
  # An address of the host's own, on loopback, so it exists whatever Docker or
  # Podman do: a container reaches it through its bridge's gateway, and a
  # rootless one through pasta. Outside Docker's (172.17-31, 192.168) and
  # Podman's (10.88, and 10.89 upward) default pools; on loopback with a /32, it
  # hides at most that one address of a network that happens to use it.
  containerResolver = "10.53.0.53";
in {
  services.resolved.enable = true;
  services.resolved.settings.Resolve = {
    DNS = [
      "9.9.9.9#dns.quad9.net"
      "149.112.112.112#dns.quad9.net"
      "2620:fe::fe#dns.quad9.net"
      "2620:fe::9#dns.quad9.net"
    ];
    DNSOverTLS = true;
    Domains = ["~."];
    # mDNS would still ask the LAN for *.local names in plain text.
    MulticastDNS = false;
    DNSStubListenerExtra = containerResolver;
  };
  # Early, like NixOS's firewall: before networking, so the address is there
  # before any container starts. resolved needs no ordering against it: its
  # extra listener binds with IP_FREEBIND. There is no ExecStop on purpose: a
  # switch that restarts this unit, or stopping it, must not take the address
  # away while containers run, or their next lookup would leave by the default
  # route in plain text. It goes with the reboot, and `ip address replace` makes
  # a second start harmless.
  systemd.services.container-dns-address = {
    description = "Loopback address for containers' DNS (${containerResolver})";
    unitConfig.DefaultDependencies = false;
    wantedBy = ["sysinit.target"];
    wants = ["network-pre.target"];
    before = ["network-pre.target"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.iproute2}/bin/ip address replace ${containerResolver}/32 dev lo";
    };
  };

  # NetworkManager would otherwise still hand resolved the router's server and
  # DHCP's search domains, which would route matching lookups to the router.
  # dns = "none" only stops it writing resolv.conf; its resolved plugin is a
  # separate switch. mkForce: NixOS's resolved module sets "systemd-resolved".
  networking.networkmanager.dns = lib.mkForce "none";
  networking.networkmanager.settings.main."systemd-resolved" = false;

  # Containers can't reach the host's 127.0.0.53, so Docker and Podman would hand
  # them Quad9's addresses for plain port-53 lookups instead. Point them at
  # resolved on the loopback address above: Docker's default bridge and its
  # BuildKit builds directly, user-defined networks through Docker's embedded
  # resolver, and Podman's containers, rootful or rootless, named network or not.
  # A container that sets its own DNS server (Compose `dns:`) still uses that.
  virtualisation.docker.daemon.settings.dns = [containerResolver];
  virtualisation.containers.containersConf.settings.containers.dns_servers = [containerResolver];
  networking.firewall.extraInputRules = ''
    iifname "docker0" meta l4proto { tcp, udp } th dport 53 accept comment "containers' DNS to resolved"
    iifname "br-*" meta l4proto { tcp, udp } th dport 53 accept comment "containers' DNS to resolved"
    iifname "podman*" meta l4proto { tcp, udp } th dport 53 accept comment "containers' DNS to resolved"
  '';
}
