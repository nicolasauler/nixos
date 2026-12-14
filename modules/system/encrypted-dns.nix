# DNS over TLS for a machine that stays on known networks (desktop): every
# lookup, its containers' included, goes encrypted to Quad9, so nothing between
# here and Quad9 can read or forge it. tests/encrypted-dns.nix shows the
# containers' half.
#
# What it costs: names only the LAN knows (the router's own) don't resolve, and
# a network that blocks TCP 853 has no DNS; there is no plain fallback. Tailscale's
# names still resolve: tailscaled gives resolved its own server for them on
# tailscale0, inside the tunnel, with TLS off on that link.
{lib, ...}: let
  # Docker's default bridge address. resolved also listens here, binding before
  # docker0 exists (IP_FREEBIND), so containers can reach it.
  containerResolver = "172.17.0.1";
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

  # NetworkManager would otherwise still hand resolved the router's server and
  # DHCP's search domains, which would route matching lookups to the router.
  # dns = "none" only stops it writing resolv.conf; its resolved plugin is a
  # separate switch. mkForce: NixOS's resolved module sets "systemd-resolved".
  networking.networkmanager.dns = lib.mkForce "none";
  networking.networkmanager.settings.main."systemd-resolved" = false;

  # Containers can't reach the host's 127.0.0.53, so Docker and Podman would hand
  # them Quad9's addresses for plain port-53 lookups instead. Point them at
  # resolved on the bridge: Docker's default bridge and its BuildKit builds
  # directly, user-defined networks through Docker's embedded resolver, Podman's
  # containers (rootful and rootless) through the same address, which needs
  # Docker running.
  virtualisation.docker.daemon.settings.dns = [containerResolver];
  virtualisation.containers.containersConf.settings.containers.dns_servers = [containerResolver];
  networking.firewall.extraInputRules = ''
    iifname "docker0" meta l4proto { tcp, udp } th dport 53 accept comment "containers' DNS to resolved"
    iifname "br-*" meta l4proto { tcp, udp } th dport 53 accept comment "containers' DNS to resolved"
    iifname "podman*" meta l4proto { tcp, udp } th dport 53 accept comment "containers' DNS to resolved"
  '';
}
