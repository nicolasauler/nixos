# Behavioural proof of modules/system/encrypted-dns.nix's container half:
# containers on Docker's default bridge, on a Docker user-defined network, and
# under rootful Podman all resolve through the host's resolved, where the TLS
# and split-DNS policy lives, instead of getting Quad9's addresses for plain
# lookups of their own.
#
# The VM has no Internet, so the probe name comes from /etc/hosts, which resolved
# answers from. A container that bypassed resolved would ask Quad9's addresses
# directly and get nothing, so the answer itself shows the path. The image is a
# busybox built here; nothing is pulled from a registry.
{pkgs, ...}: let
  probe = pkgs.dockerTools.buildImage {
    name = "dns-probe";
    tag = "latest";
    copyToRoot = pkgs.buildEnv {
      name = "dns-probe-root";
      paths = [pkgs.busybox];
      pathsToLink = ["/bin"];
    };
  };
  image = "dns-probe:latest";
in
  pkgs.testers.runNixOSTest {
    name = "encrypted-dns";

    nodes.machine = {
      imports = [../modules/system/encrypted-dns.nix];
      # desktop's firewall backend, where the module's input rules live
      networking.nftables.enable = true;
      virtualisation.docker.enable = true;
      virtualisation.podman.enable = true;
      virtualisation.memorySize = 2048;
      networking.hosts."192.0.2.10" = ["probe.test"];
    };

    testScript = ''
      machine.wait_for_unit("docker.service")
      machine.wait_for_unit("systemd-resolved.service")
      machine.succeed("docker load < ${probe}")


      def resolves(cmd):
          out = machine.succeed(cmd)
          assert "192.0.2.10" in out, out


      with subtest("Docker's default bridge gets the host's resolved, not Quad9"):
          conf = machine.succeed("docker run --rm ${image} cat /etc/resolv.conf")
          assert "nameserver 172.17.0.1" in conf, conf
          assert "9.9.9.9" not in conf and "2620:fe" not in conf, conf
          resolves("docker run --rm ${image} nslookup probe.test")

      with subtest("a user-defined network resolves through resolved too"):
          machine.succeed("docker network create probe-net")
          resolves("docker run --rm --network probe-net ${image} nslookup probe.test")

      with subtest("rootful Podman resolves through resolved"):
          machine.succeed("podman load < ${probe}")
          conf = machine.succeed("podman run --rm ${image} cat /etc/resolv.conf")
          assert "172.17.0.1" in conf, conf
          resolves("podman run --rm ${image} nslookup probe.test")
    '';
  }
