# Behavioural proof of modules/system/encrypted-dns.nix's container half:
# containers resolve through the host's resolved, where the TLS and split-DNS
# policy lives, instead of getting Quad9's addresses for plain lookups of their
# own. Docker's default bridge, a Docker user-defined network, a BuildKit build
# step, and Podman's default and named networks, on one machine; and Podman on
# a machine where Docker never runs, which shows the resolver address doesn't
# depend on Docker's bridge.
#
# The VMs have no Internet, so the probe name comes from /etc/hosts, which
# resolved answers from. A container that bypassed resolved would ask Quad9's
# addresses directly and get nothing, so the answer itself shows the path. The
# image is a busybox built here; nothing is pulled from a registry.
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
  buildContext = pkgs.writeTextDir "Dockerfile" ''
    FROM ${image}
    RUN nslookup probe.test | grep 192.0.2.10
  '';
  node = docker: {
    imports = [../modules/system/encrypted-dns.nix];
    # desktop's firewall backend, where the module's input rules live
    networking.nftables.enable = true;
    virtualisation.docker.enable = docker;
    virtualisation.podman.enable = true;
    virtualisation.memorySize = 2048;
    networking.hosts."192.0.2.10" = ["probe.test"];
  };
in
  pkgs.testers.runNixOSTest {
    name = "encrypted-dns";

    nodes = {
      machine = node true;
      # Podman alone: no docker0, ever
      podmanonly = node false;
    };

    testScript = ''
      start_all()


      def resolves(m, cmd):
          out = m.succeed(cmd)
          assert "192.0.2.10" in out, out


      machine.wait_for_unit("docker.service")
      machine.wait_for_unit("systemd-resolved.service")
      machine.succeed("docker load < ${probe}")

      with subtest("Docker's default bridge gets the host's resolved, not Quad9"):
          conf = machine.succeed("docker run --rm ${image} cat /etc/resolv.conf")
          assert "nameserver 10.53.0.53" in conf, conf
          assert "9.9.9.9" not in conf and "2620:fe" not in conf, conf
          resolves(machine, "docker run --rm ${image} nslookup probe.test")

      with subtest("a user-defined network resolves through resolved too"):
          machine.succeed("docker network create probe-net")
          resolves(machine, "docker run --rm --network probe-net ${image} nslookup probe.test")

      with subtest("a BuildKit build step resolves through resolved"):
          machine.succeed("DOCKER_BUILDKIT=1 docker build --progress=plain -t probe-build ${buildContext}")

      with subtest("stopping or restarting the address unit keeps a running container's DNS"):
          machine.succeed("docker run -d --name keep ${image} sleep 3600")
          for action in ("stop", "restart"):
              machine.succeed(f"systemctl {action} container-dns-address.service")
              machine.succeed("ip -4 address show dev lo | grep -q 'inet 10.53.0.53/32'")
              resolves(machine, "docker exec keep nslookup probe.test")
          machine.succeed("docker rm -f keep")

      with subtest("rootful Podman, default and named networks, resolves through resolved"):
          machine.succeed("podman load < ${probe}")
          conf = machine.succeed("podman run --rm ${image} cat /etc/resolv.conf")
          assert "10.53.0.53" in conf, conf
          resolves(machine, "podman run --rm ${image} nslookup probe.test")
          machine.succeed("podman network create probe-pnet")
          resolves(machine, "podman run --rm --network probe-pnet ${image} nslookup probe.test")

      with subtest("with no Docker at all, Podman still resolves through resolved"):
          podmanonly.wait_for_unit("systemd-resolved.service")
          podmanonly.fail("ip link show docker0")
          podmanonly.succeed("podman load < ${probe}")
          resolves(podmanonly, "podman run --rm ${image} nslookup probe.test")
    '';
  }
