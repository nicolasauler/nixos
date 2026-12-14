# Each rehearsal starts from the installer VM's own disk (vda), makes a
# separate GPT disk (vdb) and exercises the packaged commands on it. The EFI
# tests then take vda's loader away: firmware has to boot vdb's ESP, not a
# direct kernel supplied by the test driver. As in nixpkgs' systemd-initrd-
# luks-{password,tpm2} tests, store paths are shared with the host.
{
  pkgs,
  tools,
}: let
  inherit (pkgs) lib;
  rootId = "ae32e317-7d63-482b-8603-80c8866525c6";
  cut = pkgs.runCommand "fde-cut.so" {nativeBuildInputs = [pkgs.stdenv.cc];} ''
    $CC -Wall -Werror -shared -fPIC ${./fde-cut.c} -ldl -o "$out"
  '';
  test = scenario: let
    efi = scenario != "interruptions";
    tpm = scenario == "tpm";
  in
    pkgs.testers.runNixOSTest {
      name = "fde-${scenario}";
      nodes.machine = {
        virtualisation = {
          memorySize = 3072;
          cores = 2;
          emptyDiskImages = [816] ++ lib.optional (scenario == "restore") 1024;
          useBootLoader = efi;
          useEFIBoot = efi;
          mountHostNixStore = true;
          tpm.enable = tpm;
          efi.OVMF = pkgs.OVMFFull;
        };
        boot.loader.systemd-boot.enable = efi;
        boot.initrd.availableKernelModules = lib.optional tpm "tpm_tis";
        environment.systemPackages = with pkgs; [cryptsetup dosfstools e2fsprogs gptfdisk nixos-enter];
        specialisation.installed.configuration = lib.mkIf efi {
          virtualisation.bootPartition = "/dev/vdb1";
          # The driver reads complete lines. Password prompts have no
          # newline and after the first prompt the kernel can fall silent.
          boot.initrd.systemd.services.prompt-lines = lib.mkIf (scenario != "restore") {
            wantedBy = ["initrd.target"];
            unitConfig.DefaultDependencies = false;
            script = ''
              i=0
              while [ "$i" -lt 120 ] && [ ! -b /dev/mapper/root ]; do
                sleep 1
                echo >/dev/ttyS0
                i=$((i + 1))
              done
            '';
          };
          virtualisation.rootDevice =
            if scenario == "restore"
            then "/dev/vdb2"
            else "/dev/mapper/root";
          boot.initrd.luks.devices = lib.mkIf (scenario != "restore") (lib.mkVMOverride {
            root = {
              device = "/dev/disk/by-partuuid/${rootId}";
              allowDiscards = true;
              crypttabExtraOpts = ["tpm2-device=auto"];
            };
          });
        };
      };
      testScript = {nodes, ...}: let
        installed = nodes.machine.specialisation.installed.configuration.system.build.toplevel;
      in
        ''
          from datetime import timedelta

          machine.wait_for_unit("multi-user.target")
          disk_id = "9c713449-0dc2-4898-8549-15cbffa822a6"
          esp_id = "66b13af2-7fff-4180-ac02-d0fb5ea33ab0"
          root_id = "${rootId}"
          swap_id = "c679c133-a9c7-474b-b01d-10be0eb7a60b"
          fs_id = "6413a65f-3c8d-4354-a449-c51879bc66dc"
          flags = (f"--disk /dev/vdb --disk-uuid {disk_id} --disk-bytes {816 << 20} "
                   f"--esp-partuuid {esp_id} --esp-bytes {256 << 20} "
                   f"--root-partuuid {root_id} --root-bytes {512 << 20} --fs-uuid {fs_id} "
                   f"--swap-partuuid {swap_id} --swap-bytes {32 << 20}")
          machine.succeed(f"sgdisk -U {disk_id} -n 1:2048:+256M -t 1:ef00 -u 1:{esp_id} "
                          f"-n 2:0:+512M -t 2:8300 -u 2:{root_id} -n 3:0:+32M -t 3:8200 -u 3:{swap_id} /dev/vdb",
                          "udevadm settle", "mkfs.vfat -F32 /dev/vdb1", "mkdir -p /mnt")
          # Disposable VM input, not a credential. Supply one line per prompt
          # (repair, resume and open can all ask on the same run).
          unlock = "printf testdisk"
          convert = f"printf 'testdisk\\n%.0s' {{1..8}} | ${tools.fde-encrypt}/bin/fde-encrypt {flags}"


          def populate():
              machine.succeed(f"mkfs.ext4 -F -b 4096 -U {fs_id} /dev/vdb2", "mount /dev/vdb2 /mnt",
                              "mkdir -p /mnt/data /mnt/boot /mnt/etc /mnt/nix/store /mnt/nix/var/nix/profiles",
                              "touch /mnt/etc/NIXOS", "echo original > /mnt/data/message",
                              "dd if=/dev/urandom of=/mnt/data/random bs=1M count=288",
                              "truncate -s 100M /mnt/data/sparse", "cd /mnt && sha256sum data/* > sums")
              checksums = machine.succeed("cat /mnt/sums")
              machine.succeed("umount /mnt", "dd if=/dev/urandom of=/dev/vdb3 bs=1M count=32 conv=fsync")
              return checksums


          def check_files(prefix):
              assert machine.succeed(f"cat {prefix}/sums") == expected
              machine.succeed(f"cd {prefix} && sha256sum -c sums")


          def check_encrypted():
              machine.succeed("cmp -n 32M /dev/vdb3 /dev/zero", "test ! -e /dev/mapper/root",
                              f"{unlock} | cryptsetup open /dev/vdb2 root", "mount /dev/mapper/root /mnt")
              check_files("/mnt")
              machine.succeed("umount /mnt", "cryptsetup close root")


          expected = populate()
        ''
        + lib.optionalString efi ''

          def reinstall(device):
              # nixos-enter sees an existing system profile, with the VM's
              # shared store bind-mounted as it will be in the running guest.
              machine.succeed(f"mount {device} /mnt", "mount /dev/vdb1 /mnt/boot",
                              "mount --bind /nix/store /mnt/nix/store",
                              "ln -s ${installed} /mnt/nix/var/nix/profiles/system-1-link",
                              "ln -s system-1-link /mnt/nix/var/nix/profiles/system",
                              "nixos-enter -c 'NIXOS_INSTALL_BOOTLOADER=1 /nix/var/nix/profiles/system/bin/switch-to-configuration boot'",
                              "test -s /mnt/boot/EFI/BOOT/BOOTX64.EFI", "umount -R /mnt")


          def boot():
              machine.succeed("sync")
              machine.crash()
              machine.start()


          def answer(prompt, text):
              machine.wait_for_console_text(prompt, timeout=timedelta(seconds=70))
              machine.send_console(text + "\n")


          def installed_root(device):
              machine.wait_for_unit("multi-user.target", timeout=timedelta(seconds=90))
              assert machine.succeed("findmnt -nro SOURCE /").strip() == device
              machine.succeed("test $(findmnt -nro SOURCE /boot) = /dev/vdb1")
              check_files("/")


          machine.succeed("mv /boot/EFI /boot/rescue")
        ''
        + lib.optionalString (scenario == "restore") ''
          with subtest("Back up a bootable system, then close and reopen the backup drive"):
              reinstall("/dev/vdb2")
              connect = f"{unlock} | cryptsetup open /dev/vdc external"
              backup = "${tools.fde-backup}/bin/fde-backup"
              restore = "${tools.fde-restore}/bin/fde-restore"
              machine.succeed(f"{unlock} | cryptsetup luksFormat -q --iter-time=10 /dev/vdc -", connect,
                              "mkfs.ext4 /dev/mapper/external", "mount /dev/mapper/external /mnt",
                              "fallocate -l 512M /mnt/reserved")
              machine.fail(f"{backup} {flags} /mnt")
              machine.succeed("test ! -e /mnt/fde-backup", "rm /mnt/reserved",
                              f"{backup} {flags} /mnt", "umount /mnt", "cryptsetup close external", connect,
                              "mount /dev/mapper/external /mnt", f"{backup} {flags} --verify /mnt")

          with subtest("Unconfirmed or damaged backups must not change the target"):
              machine.succeed("dd if=/dev/zero of=/dev/vdb1 bs=1M count=256", "wipefs -a /dev/vdb2",
                              f"{unlock} | cryptsetup luksFormat -q --iter-time=10 /dev/vdb2 -")
              machine.fail(f"{restore} {flags} /mnt")
              machine.succeed("echo corrupted >> /mnt/fde-backup/esp.img")
              machine.fail(f"{restore} {flags} --confirm-plaintext /mnt")
              machine.succeed("cryptsetup isLuks /dev/vdb2", "truncate -s 256M /mnt/fde-backup/esp.img")

          with subtest("Restore to raw ext4 and boot from the restored ESP"):
              machine.succeed(f"{restore} {flags} --confirm-plaintext /mnt", "umount /mnt", "cryptsetup close external")
              boot()
              installed_root("/dev/vdb2")
        ''
        + lib.optionalString (scenario == "encrypt" || tpm) ''
          with subtest("Wrong identity, mounted root and busy swap stop before shrinking"):
              before = machine.succeed("sha256sum /dev/vdb2 /dev/vdb3")
              machine.fail(convert.replace(fs_id, esp_id))
              machine.fail(convert.replace(swap_id, root_id))
              machine.fail(convert.replace(str(512 << 20), str(510 << 20)))
              machine.succeed("mount -o ro,noload /dev/vdb2 /mnt")
              machine.fail(convert)
              machine.succeed("umount /mnt", "cryptsetup open --type plain --key-file /dev/zero /dev/vdb3 busy")
              machine.fail(convert)
              machine.succeed("cryptsetup close busy")
              assert machine.succeed("sha256sum /dev/vdb2 /dev/vdb3") == before

          with subtest("Encrypt and verify every file"):
              print(machine.succeed(convert))
              check_encrypted()

          with subtest("A completed conversion needs neither resizing nor another swap wipe"):
              done = machine.succeed(convert)
              assert "Done." in done and "reencrypt" not in done and "resize2fs" not in done and "blkdiscard" not in done

        ''
        + lib.optionalString (scenario == "encrypt") ''
          with subtest("One leftover plaintext sector fails the wipe gate and closes the mapping"):
              # Reinsert the ext4 superblock sector at its data-shift offset.
              sector = (496 << 11) + 2
              machine.succeed(f"{unlock} | cryptsetup open /dev/vdb2 root",
                              "dd if=/dev/mapper/root of=/run/clear skip=2 count=1",
                              "cryptsetup close root", f"dd if=/dev/vdb2 of=/run/saved skip={sector} count=1",
                              f"dd if=/run/clear of=/dev/vdb2 seek={sector} conv=notrunc,fsync")
              assert "unwiped" in machine.fail(convert)
              machine.succeed("test ! -e /dev/mapper/root",
                              f"dd if=/run/saved of=/dev/vdb2 seek={sector} conv=notrunc,fsync")
        ''
        + lib.optionalString (scenario == "encrypt" || tpm) ''
          with subtest("Reinstall the bootloader from the existing system in nixos-enter"):
              machine.succeed(f"{unlock} | cryptsetup open /dev/vdb2 root")
              reinstall("/dev/mapper/root")
              machine.succeed("cryptsetup close root")

          password_prompt = "Please enter passphrase for disk root"
        ''
        + lib.optionalString (scenario == "encrypt") ''
          with subtest("The wrong passphrase fails; the right one boots the encrypted disk"):
              boot()
              # A human might not have the passphrase ready at the first prompt.
              import time
              machine.wait_for_console_text(password_prompt, timeout=timedelta(seconds=70))
              time.sleep(12)
              machine.send_console("not-it\n")
              machine.wait_for_console_text("Failed to activate with specified passphrase", timeout=timedelta(seconds=30))
              answer(password_prompt, "testdisk")
              installed_root("/dev/mapper/root")
        ''
        + lib.optionalString tpm ''
          pin_prompt = "Please enter LUKS2 token PIN"


          def enroll(pcr, replace=False):
              wipe = "--wipe-slot=tpm2" if replace else ""
              machine.succeed(f"PASSWORD=testdisk NEWPIN=7272 systemd-cryptenroll {wipe} "
                              f"--tpm2-device=auto --tpm2-pcrs={pcr} --tpm2-with-pin=yes "
                              "--tpm2-argon2id-memory=64M --tpm2-argon2id-iterations=3 /dev/vdb2")


          def fallback(pin):
              # systemd can try the generic LUKS2 token and then the TPM
              # plugin before asking for the passphrase. Never supply the
              # latter to a PIN prompt.
              for attempt in range(8):
                  machine.wait_for_console_text(f"{pin_prompt}|Please enter TPM2 PIN|{password_prompt}",
                                                timeout=timedelta(seconds=45))
                  console = machine.get_console_log()
                  if console.rfind(password_prompt) > console.rfind(" PIN:"):
                      machine.send_console("testdisk\n")
                      return
                  machine.send_console(pin + "\n")
              raise AssertionError("No passphrase fallback")


          with subtest("The PIN alone unlocks the disk on the enrolled PCR 7"):
              enroll("7")
              boot()
              answer(pin_prompt, "7272")
              installed_root("/dev/mapper/root")

          with subtest("A deliberately different PCR 7 requires the passphrase"):
              enroll("7:sha256=" + "ab" * 32, replace=True)
              boot()
              fallback("7272")
              installed_root("/dev/mapper/root")

          with subtest("Replacing only the TPM slot restores PIN boot"):
              enroll("7", replace=True)
              boot()
              answer(pin_prompt, "7272")
              installed_root("/dev/mapper/root")

          # Leave wrong guesses until last: the virtual TPM, like a real
          # one, can temporarily lock out even an otherwise correct PIN.
          with subtest("Wrong PINs still leave the passphrase available"):
              boot()
              answer(pin_prompt, "1111")
              fallback("1111")
              installed_root("/dev/mapper/root")
        ''
        + lib.optionalString (scenario == "interruptions") ''
          for event, offset in [("grow", 0), ("SIGINT", 256), ("power cut", 256), ("last chunk", 16)]:
              with subtest(event):
                  if event != "grow":
                      expected = populate()
                  if event == "SIGINT":
                      # An earlier run could have stopped after shrinking.
                      machine.succeed("e2fsck -fp /dev/vdb2", "resize2fs /dev/vdb2 458752K")
                  machine.succeed("rm -f /run/cut /run/status",
                                  f"(set +e; export LD_PRELOAD=${cut} CUT={offset}; {convert}; echo $? > /run/status) "
                                  "> /run/convert.log 2>&1 < /dev/null &")
                  machine.wait_until_succeeds("test -s /run/cut || test -s /run/status", timeout=timedelta(seconds=90))
                  first_run = machine.succeed("cat /run/convert.log")
                  print(first_run)
                  if event == "SIGINT":
                      assert "resize2fs /dev/vdb2" not in first_run
                  pid, position = machine.succeed("cat /run/cut").split()
                  tool = "resize2fs" if event == "grow" else "cryptsetup"
                  machine.succeed(f"grep -x {tool} /proc/{pid}/comm")
                  if event != "grow":
                      assert int(position) == offset << 20
                  if event == "SIGINT":
                      machine.succeed(f"kill -INT {pid}", f"kill -CONT {pid}")
                      machine.wait_until_succeeds("test -s /run/status", timeout=timedelta(seconds=30))
                      machine.succeed("test $(cat /run/status) != 0")
                  else:
                      machine.crash()
                      machine.wait_for_unit("multi-user.target")
                  resumed = machine.succeed(convert)
                  print(resumed)
                  assert "--encrypt" not in resumed and "resize2fs /dev/vdb2" not in resumed
                  if event in ("power cut", "last chunk"):
                      assert "luksHeaderBackup" in resumed and "cryptsetup repair" in resumed
                      machine.succeed("cryptsetup isLuks /run/fde.*/before-resume.luks")
                  if event == "SIGINT":
                      assert "--resume-only" in resumed and "cryptsetup repair" not in resumed
                  if event == "grow":
                      assert "resize2fs /dev/mapper/root" in resumed
                  check_encrypted()
        '';
    };
in {
  fde-restore = test "restore";
  fde-encrypt = test "encrypt";
  fde-interruptions = test "interruptions";
  fde-tpm = test "tpm";
}
