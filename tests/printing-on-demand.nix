# Behavioural proof of modules/services/printing.nix: a printer that announces
# itself over mDNS prints with no driver and no queue configured, cupsd runs only
# while something needs it, and nothing on the network can reach it or wake it.
#
# Why a VM and not an eval assertion. Reading startWhenNeeded back proves a
# socket unit exists, not that cupsd ever leaves: the idle exit is decided at
# runtime by cupsd itself (scheduler/main.c), from the web interface setting and
# from whatever it has scheduled, such as a kept job file's expiry. Driverless
# printing is a chain nothing evaluates, either: Avahi has to be the only mDNS
# stack next to systemd-resolved, libcups has to list the printer as a temporary
# queue, cupsd has to create that queue for an ordinary user and resolve the
# printer's .local name through nss-mdns (nixpkgs#395253 is that step failing),
# and the job has to arrive.
#
# The printer is CUPS's own IPP Everywhere simulator, ippeveprinter, announced
# through Avahi on its own node; it keeps what it receives (-k), so the test sees
# the document arrive. It starts only after the first control, so nothing but its
# announcement can have told the laptop it exists, and /etc/hosts names the nodes
# but not their .local names. It serves ipps with a self-signed certificate, as
# real printers do, and CUPS takes that over plain ipp.
#
# Each job goes through a command (-c) that waits while a hold file exists, so the
# test decides how long a job keeps the printer busy (without one, ippeveprinter
# finishes a job after a random 5-15 s). The last subtest holds job 2 there, so
# the printer turns the next job away as busy: CUPS 2.4.20's ipp backend then gave
# up after 10 s and reported that job printed, which
# modules/services/cups-ipp-backend-retry.patch undoes.
#
# The control node is the same module with its three on-demand settings back at
# their nixpkgs defaults. It is what makes "cupsd exited" mean something: without
# it, the exit could just as well be a crash, a unit timeout, or CUPS always
# behaving that way. Measured while writing this: the control's cupsd starts a
# second after cups-browsed, at boot, and never exits; the laptop's exits 70-77 s
# after the job completes, over two runs (IdleExitTimeout is 60 s).
#
# The laptops enable systemd-resolved because precision does. That gives them
# precision's NSS order (mdns4_minimal before resolve) and, until the module
# turned it off, precision's second mDNS stack: both laptops logged avahi-daemon's
# "another IPv4 mDNS stack" warning.
#
# `lpstat -r` is no proof that cupsd is back: it says "scheduler is running" as
# soon as systemd accepts the connection on the socket (measured: 0.02 s, while
# the unit was still starting). So the last subtest prints again.
#
# The laptop is a print client, not a print server. From the printer, TCP 631
# (cupsd) and 515 (cups-lpd, a socket unit CUPS ships and nothing enables) don't
# answer, and knocking on them doesn't start cupsd. Reading listenAddresses and
# openFirewall back would only restate two defaults; what answers is the socket
# unit NixOS generates from them, what the firewall lets through, and units no
# option names. It runs before anything on the laptop has talked to cupsd, and
# asks whether cups.service ever left "inactive", not whether it is running: a
# socket-started cupsd spends its first moments "activating", which is not
# running either (measured with 631 opened: "activating" right after the knock).
# Its control is the same probe, from the laptop to the printer's open port, once
# ippeveprinter is up (starting it earlier would announce the printer before the
# "nothing to print to" control): without it, "doesn't answer" could just as well
# be a probe that never connects.
#
# No private input and no credential: the users have no password, the printer
# takes jobs unauthenticated, and the only document is a generated test page, so
# this is safe for the public CI job.
{pkgs, ...}: let
  user = "nic";
  service = "No Quarter Test";
  # CUPS's temporary-queue name for that DNS-SD service name
  queue = "No_Quarter_Test";
  port = 8631;
  spool = "/var/lib/ippeveprinter";
  hold = "/run/hold-jobs";
  holdJobs = pkgs.writeShellScript "hold-jobs" ''
    while [ -e ${hold} ]; do sleep 0.2; done
  '';
  page = pkgs.runCommand "test-page.pdf" {nativeBuildInputs = [pkgs.ghostscript];} ''
    gs -q -dNOPAUSE -dBATCH -sDEVICE=pdfwrite -sOutputFile=$out \
      -c '/Helvetica findfont 24 scalefont setfont 72 720 moveto (No Quarter) show showpage'
  '';
  # Avahi starts only once this node's test-network addresses are up. A global IPv6
  # address that appears while avahi-daemon is still probing its host name makes it
  # conflict with itself and rename the host to <name>-2: CI run 40576252489 came up
  # as laptop-2.local, so laptop.local never resolved. Adding the address mid-probe
  # did it 6 times in 16; restarting Avahi with the address in place, 0 in 8. These
  # addresses come from network-addresses-eth1.service, which raced avahi-daemon at
  # boot. It needs Wants= as well as After=: only the eth1 device unit wants that
  # service, so on a boot where Avahi's start job runs before udev has announced
  # eth1, After= has nothing to wait for (CI run 40584145029: Avahi started 0.7 s
  # before the address configuration began).
  avahiAfterAddresses = {
    systemd.services.avahi-daemon = {
      wants = ["network-addresses-eth1.service"];
      after = ["network-addresses-eth1.service"];
    };
  };
  laptopWith = discovery: extra: {
    # avahiAfterAddresses only where Avahi runs: on a node without it, naming the
    # unit would create a stray avahi-daemon.service.
    imports =
      [
        ../modules/services/printing.nix
        extra
      ]
      ++ pkgs.lib.optional discovery avahiAfterAddresses;
    local.printing.discovery.enable = discovery;
    # precision's firewall backend
    networking.nftables.enable = true;
    # precision's resolver, so NSS has precision's hosts order and resolved is
    # there to be a second mDNS stack
    services.resolved.enable = true;
    users.users.${user}.isNormalUser = true;
  };
  laptop = laptopWith true;
in
  pkgs.testers.runNixOSTest {
    name = "printing-on-demand";

    nodes = {
      laptop = laptop {};

      # The control: the same module, its three on-demand settings back at the
      # nixpkgs defaults.
      stock = laptop ({lib, ...}: {
        services.printing = {
          webInterface = lib.mkForce true;
          extraConf = lib.mkForce "";
          browsed.enable = lib.mkForce true;
        };
      });

      # precision's default: the module with discovery off. It prints only to a
      # queue made with the printer's URI.
      quiet = laptopWith false {};

      printer = {pkgs, ...}: {
        imports = [avahiAfterAddresses];
        services.avahi = {
          enable = true;
          settings.publish = {
            disable-publishing = false;
            disable-user-service-publishing = false;
            publish-addresses = true; # what userServices implied
          };
        };
        networking.firewall.allowedTCPPorts = [port];
        # Not wanted by any target: the test starts it after the first control.
        systemd.services.ippeveprinter = {
          after = ["avahi-daemon.service"];
          requires = ["avahi-daemon.service"];
          serviceConfig = {
            # -K: somewhere writable for the self-signed certificate it serves
            # ipps with, which CUPS prefers when a printer offers both
            ExecStart = "${pkgs.cups}/bin/ippeveprinter -v -p ${toString port} -d ${spool} -k -K ${spool}/ssl -c ${holdJobs} '${service}'";
            StateDirectory = ["ippeveprinter" "ippeveprinter/ssl"];
            # ippeveprinter can abort right at startup, on an assertion in
            # libavahi-client's D-Bus glue (dbus-watch-glue.c:91, request_dispatch;
            # once in two local runs). It is the test's printer, not what the test
            # is about, so start it again instead of waiting out its port.
            Restart = "on-failure";
            RestartSec = 1;
          };
        };
      };
    };

    testScript = {nodes, ...}: ''
      import time
      from datetime import timedelta

      start_all()
      for m in (printer, laptop, stock, quiet):
          m.wait_for_unit("multi-user.target")


      def running(m):
          return m.execute("systemctl is-active --quiet cups.service")[0] == 0


      def received(n):
          # job n's document, kept by -k; its hold command's output, an empty
          # n-*.prn, sits next to it
          return f"find ${spool} -maxdepth 1 -type f -name '{n}-*' ! -name '*.prn' ! -empty | grep -q ."


      with subtest("from boot, cupsd is not running: only its socket and Avahi are"):
          laptop.succeed("systemctl is-active cups.socket avahi-daemon.service")
          assert not running(laptop), "cupsd is up with nothing printing"
          laptop.fail("systemctl cat cups-browsed.service")

      with subtest("control: with the defaults, cupsd is up before anything printed"):
          stock.wait_until_succeeds("systemctl is-active --quiet cups.service", timeout=timedelta(seconds=60))

      with subtest("Avahi is the only mDNS stack, and still answers for the laptop's name"):
          listeners = laptop.succeed("ss -Hlunp 'sport = :5353'").strip().splitlines()
          assert listeners and all('"avahi-daemon"' in l for l in listeners), listeners
          laptop.fail("journalctl -u avahi-daemon.service | grep -q 'another IPv4 mDNS stack'")
          printer.wait_until_succeeds("avahi-resolve-host-name -4 laptop.local | grep -q '^laptop.local'", timeout=timedelta(seconds=30))

      with subtest("from the network, neither cupsd nor cups-lpd answers, and knocking doesn't wake cupsd"):
          # the name resolves, so a failed connect is the port and not the lookup
          printer.succeed("getent hosts laptop")
          for p in (631, 515):
              printer.fail(f"timeout 5 bash -c '</dev/tcp/laptop/{p}'")
          started = laptop.succeed("systemctl show -P InactiveExitTimestampMonotonic cups.service").strip()
          assert started == "0", f"cups.service left inactive at {started} us, so something woke it"

      with subtest("control: before any printer announces itself, there is nothing to print to"):
          assert "${queue}" not in laptop.succeed("lpstat -e || true")
          laptop.fail("runuser -u ${user} -- lp -d ${queue} ${page}")

      with subtest("a printer announced over mDNS appears as a temporary queue"):
          printer.systemctl("start ippeveprinter.service")
          printer.wait_for_open_port(${toString port})
          laptop.wait_until_succeeds("lpstat -e | grep -qx ${queue}", timeout=timedelta(seconds=60))

      with subtest("control: the same probe, from the laptop, reaches the printer's open port"):
          laptop.succeed("timeout 5 bash -c '</dev/tcp/printer/${toString port}'")

      with subtest("an ordinary user prints to it, with no driver and no queue configured"):
          laptop.succeed("runuser -u ${user} -- lp -d ${queue} ${page}")
          # job 1's document, in whichever format CUPS picked from the printer's
          # list (it rasterises to image/urf here), then the laptop's side of it
          printer.wait_until_succeeds(received(1), timeout=timedelta(seconds=120))
          laptop.wait_until_succeeds("lpstat -W completed -o ${queue} | grep -q '^${queue}-1 '", timeout=timedelta(seconds=120))
          completed = time.monotonic()

      with subtest("cupsd exits by itself once idle"):
          laptop.wait_until_fails("systemctl is-active --quiet cups.service", timeout=timedelta(seconds=180))
          print(f"cupsd exited {time.monotonic() - completed:.0f} s after the job completed")
          laptop.succeed("journalctl -u cups.service | grep -q 'will restart on demand'")

      with subtest("control: with the defaults, cupsd is still up after the same idle time"):
          assert running(stock), "the control's cupsd exited too"
          stock.fail("journalctl -u cups.service | grep -q 'will restart on demand'")

      with subtest("the next print starts cupsd again, and prints"):
          # job 2 keeps the printer busy until the last subtest lets it go
          printer.succeed("touch ${hold}")
          laptop.succeed("systemctl is-active cups.socket")
          laptop.succeed("runuser -u ${user} -- lp -d ${queue} ${page}")
          laptop.wait_for_unit("cups.service")
          # the printer numbers its own jobs, so the second document is 2-*
          printer.wait_until_succeeds(received(2), timeout=timedelta(seconds=120))

      with subtest("with discovery off, nothing on the laptop speaks mDNS"):
          quiet.fail("systemctl cat avahi-daemon.service")
          listeners = quiet.succeed("ss -Hlunp 'sport = :5353'").strip()
          assert listeners == "", listeners
          assert "${queue}" not in quiet.succeed("lpstat -e || true")

      with subtest("with discovery off, a queue made from the printer's URI still prints"):
          # The printer's address, not its name: ippeveprinter refuses a Host
          # header that is neither its own .local name nor an address ("Bad Host:
          # header 'printer'"), and .local names need the mDNS this node lacks.
          quiet.succeed("lpadmin -p direct -E -v ipp://${nodes.printer.networking.primaryIPAddress}:${toString port}/ipp/print -m everywhere")
          quiet.succeed("runuser -u ${user} -- lp -d direct ${page}")
          # The printer, still busy with job 2, turns this job away; the backend
          # tries again 10 s later instead of reporting it printed.
          busy = "journalctl -u cups.service -o cat | grep -c '^\\[Job 1\\] The printer is in use'"
          quiet.wait_until_succeeds(f"test $({busy}) -ge 2", timeout=timedelta(seconds=60))
          quiet.fail("lpstat -W completed -o direct | grep -q '^direct-1 '")
          printer.succeed("rm ${hold}")
          printer.wait_until_succeeds(received(3), timeout=timedelta(seconds=120))
          quiet.wait_until_succeeds("lpstat -W completed -o direct | grep -q '^direct-1 '", timeout=timedelta(seconds=120))
    '';
  }
