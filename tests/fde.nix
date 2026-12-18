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
    efi = builtins.elem scenario ["encrypt" "restore" "tpm"];
    tpm = scenario == "tpm";
  in
    pkgs.testers.runNixOSTest {
      name = "fde-${scenario}";
      nodes.machine = {
        virtualisation = {
          memorySize = 3072;
          cores = 2;
          emptyDiskImages = [816] ++ lib.optional (builtins.elem scenario ["refusals" "restore"]) 32;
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
          # Instrumentation raises this to 300s. Make the prompt outlast
          # the default so only the generated root timeout exemption saves it.
          boot.initrd.systemd.settings.Manager.DefaultDeviceTimeoutSec = lib.mkIf (scenario == "encrypt") (lib.mkForce 8);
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

          machine.wait_for_unit("multi-user.target", timeout=timedelta(seconds=90))
          disk_id = "9c713449-0dc2-4898-8549-15cbffa822a6"
          esp_id = "66b13af2-7fff-4180-ac02-d0fb5ea33ab0"
          root_id = "${rootId}"
          swap_id = "c679c133-a9c7-474b-b01d-10be0eb7a60b"
          fs_id = "6413a65f-3c8d-4354-a449-c51879bc66dc"
          unlock = "printf testdisk"


          def layout(root_bytes):
              root_start = 257 << 11
              swap_start = root_start + root_bytes // 512
              flags = (f"--disk /dev/vdb --disk-uuid {disk_id} --disk-bytes {816 << 20} "
                       f"--esp-partuuid {esp_id} --esp-bytes {256 << 20} "
                       f"--root-partuuid {root_id} --root-bytes {root_bytes} --fs-uuid {fs_id} "
                       f"--swap-partuuid {swap_id} --swap-bytes {32 << 20} "
                       f"--esp-start 2048 --root-start {root_start} --swap-start {swap_start}")
              machine.succeed(f"sgdisk -o -a 1 -U {disk_id} -n 1:2048:+256M -t 1:ef00 -u 1:{esp_id} "
                              f"-n 2:{root_start}:{swap_start - 1} -t 2:8300 -u 2:{root_id} "
                              f"-n 3:{swap_start}:+32M -t 3:8200 -u 3:{swap_id} /dev/vdb",
                              "udevadm settle", "mkfs.vfat -F32 /dev/vdb1", "mkdir -p /mnt")
              # Disposable VM input, one line per prompt (repair, resume and open).
              return flags, f"printf 'testdisk\\n%.0s' {{1..8}} | ${tools.fde-encrypt}/bin/fde-encrypt {flags}"


          def fill_old_swap(mib):
              # Random data stands in for the old swap's per-boot ciphertext, which
              # carries no signature. Now and then random bytes look like one (CI saw
              # wipefs report ext4dev), and fde-encrypt rightly refuses such a swap;
              # draw again so the test starts from the state it means.
              for _ in range(5):
                  machine.succeed(f"dd if=/dev/urandom of=/dev/vdb3 bs=1M count={mib} conv=fsync")
                  if not machine.succeed("wipefs --noheadings --output TYPE /dev/vdb3").strip():
                      return
              raise AssertionError("five random fills of /dev/vdb3 all carried a signature")


          def populate():
              # After a power-cut case udev can still cache the previous LUKS type.
              machine.succeed(f"mkfs.ext4 -F -b 4096 -U {fs_id} /dev/vdb2", "mount -t ext4 /dev/vdb2 /mnt",
                              "mkdir -p /mnt/data /mnt/boot /mnt/etc /mnt/nix/store /mnt/nix/var/nix/profiles",
                              "touch /mnt/etc/NIXOS", "echo original > /mnt/data/message",
                              "dd if=/dev/urandom of=/mnt/data/random bs=1M count=288",
                              "truncate -s 100M /mnt/data/sparse", "cd /mnt && sha256sum data/* > sums")
              checksums = machine.succeed("cat /mnt/sums")
              machine.succeed("umount /mnt")
              fill_old_swap(32)
              return checksums


          def check_files(prefix):
              assert machine.succeed(f"cat {prefix}/sums") == expected
              machine.succeed(f"cd {prefix} && sha256sum -c sums")


          def check_encrypted():
              machine.succeed("cmp -n 32M /dev/vdb3 /dev/zero", "test ! -e /dev/mapper/root",
                              f"{unlock} | cryptsetup open /dev/vdb2 root", "mount /dev/mapper/root /mnt")
              check_files("/mnt")
              machine.succeed("umount /mnt", "cryptsetup close root")


          flags, convert = layout(512 << 20)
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
          image = machine.state_dir / "external.img"
          with image.open("wb") as disk:
              disk.truncate(1024 << 20)


          def connect_drive():
              print(machine.send_monitor_command(f"drive_add 0 id=backup,if=none,file={image},format=raw"))
              print(machine.send_monitor_command("device_add usb-storage,id=external,drive=backup"))
              machine.wait_until_succeeds("test -b /dev/sda", timeout=timedelta(seconds=15))


          with subtest("An unlocked LUKS drive still exposing plaintext cannot receive a backup"):
              reinstall("/dev/vdb2")
              connect_drive()
              connect = f"{unlock} | cryptsetup open /dev/sda external"
              backup = "${tools.fde-backup}/bin/fde-backup"
              restore = "${tools.fde-restore}/bin/fde-restore"
              machine.succeed("mkfs.ext4 -b 4096 /dev/sda 245760",
                              f"{unlock} | cryptsetup reencrypt --encrypt --init-only --type luks2 "
                              "--reduce-device-size 32M --iter-time=10 --batch-mode /dev/sda",
                              connect, "${pkgs.lvm2.bin}/bin/dmsetup table external | grep ' linear '",
                              "mount /dev/mapper/external /mnt")
              assert "one full-length" in machine.fail(f"{backup} {flags} /mnt")
              machine.succeed("test ! -e /mnt/fde-backup", "umount /mnt", "cryptsetup close external",
                              "wipefs -a /dev/sda")

          with subtest("A hidden encrypted mount cannot direct the backup to a plaintext filesystem"):
              format_drive = f"{unlock} | cryptsetup luksFormat -q --iter-time=10 /dev/sda -"
              machine.succeed(format_drive, connect, "mkfs.ext4 /dev/mapper/external",
                              "mkdir /mnt/usb", "mount /dev/mapper/external /mnt/usb",
                              "mount -t tmpfs -o size=1G tmpfs /mnt", "mkdir /mnt/usb",
                              "findmnt -nro MAJ:MIN --mountpoint /mnt/usb")
              assert "mount identity" in machine.fail(f"{backup} {flags} /mnt/usb")
              machine.succeed("test ! -e /mnt/usb/fde-backup", "umount /mnt",
                              "test ! -e /mnt/usb/fde-backup", "umount /mnt/usb")

          with subtest("An AES drive mid-rekey cannot receive a backup"):
              machine.succeed("cryptsetup close external",
                              f"{unlock} | cryptsetup reencrypt --init-only --batch-mode --iter-time=10 /dev/sda",
                              connect, "mount /dev/mapper/external /mnt",
                              "cryptsetup status external | grep 'reencryption: *in-progress'")
              targets = machine.succeed("${pkgs.lvm2.bin}/bin/dmsetup table external").splitlines()
              assert len(targets) == 1 and targets[0].split()[:4] == [
                  "0", machine.succeed("blockdev --getsz /dev/mapper/external").strip(), "crypt", "aes-xts-plain64"]
              assert "reencryption" in machine.fail(f"{backup} {flags} /mnt")
              machine.succeed("test ! -e /mnt/fde-backup", "umount /mnt", "cryptsetup close external",
                              "wipefs -a /dev/sda")

          with subtest("The live table alone cannot identify a detached backup header"):
              machine.succeed(f"{unlock} | cryptsetup luksFormat -q --iter-time=10 --header /run/detached /dev/sda -",
                              f"{connect} --header /run/detached", "mkfs.ext4 /dev/mapper/external",
                              "mount /dev/mapper/external /mnt", "cryptsetup status external | grep 'type: *n/a'")
              assert "matching LUKS backup metadata" in machine.fail(f"{backup} {flags} /mnt")
              machine.succeed("test ! -e /mnt/fde-backup", "umount /mnt", "cryptsetup close external")

          with subtest("A backup filesystem must be ext4"):
              machine.succeed(format_drive, connect, "mkfs.vfat -I /dev/mapper/external",
                              "mount -t vfat /dev/mapper/external /mnt")
              assert "backup requires ext4" in machine.fail(f"{backup} {flags} /mnt")
              machine.succeed("test ! -e /mnt/fde-backup", "umount /mnt", "wipefs -a /dev/mapper/external")

          with subtest("An external plaintext journal must not receive any backup data"):
              machine.succeed("mke2fs -F -b 4096 -O journal_dev /dev/vdc",
                              "mkfs.ext4 -F -b 4096 -J device=/dev/vdc /dev/mapper/external",
                              "mount -t ext4 -o data=journal /dev/mapper/external /mnt",
                              "findmnt -nro OPTIONS /mnt | grep -w data=journal",
                              "dumpe2fs -h /dev/mapper/external | grep 'Journal device:'")
              assert "internal ext4 journal" in machine.fail(f"{backup} {flags} /mnt")
              machine.succeed("test ! -e /mnt/fde-backup", "umount /mnt")

          with subtest("Unknown mandatory requirements on an active LUKS2 drive must stop backup"):
              machine.succeed("mkfs.ext4 -F /dev/mapper/external", "mount -t ext4 /dev/mapper/external /mnt",
                              "cryptsetup luksHeaderBackup /dev/sda --header-backup-file /run/original",
                              "cp /run/original /run/unsupported",
                              "${pkgs.python3}/bin/python3 ${./fde-requirement.py}",
                              "dd if=/run/unsupported of=/dev/sda bs=1M conv=fsync,notrunc",
                              "cryptsetup luksDump --dump-json-metadata /dev/sda | grep unknown-requirement",
                              "cryptsetup status external | grep 'type: *LUKS2'")
              machine.fail("cryptsetup status external | grep reencryption:")
              assert "mandatory LUKS2 requirements" in machine.fail(f"{backup} {flags} /mnt")
              machine.succeed("test ! -e /mnt/fde-backup",
                              "dd if=/run/original of=/dev/sda bs=1M conv=fsync,notrunc")

          with subtest("Back up a bootable system, then close and reopen the backup drive"):
              machine.succeed("fallocate -l 512M /mnt/reserved")
              machine.fail(f"{backup} {flags} /mnt")
              machine.succeed("test ! -e /mnt/fde-backup", "rm /mnt/reserved",
                              "debugfs -w -R 'set_inode_field /data/message links_count 4' /dev/vdb2",
                              "tune2fs -l /dev/vdb2 | grep 'Filesystem state: *clean'")
              source = machine.succeed("sha256sum /dev/vdb2")
              assert "e2fsck" in machine.fail(f"{backup} {flags} /mnt")
              assert machine.succeed("sha256sum /dev/vdb2") == source
              machine.succeed("test ! -e /mnt/fde-backup",
                              "debugfs -w -R 'set_inode_field /data/message links_count 1' /dev/vdb2",
                              f"{backup} {flags} /mnt", "umount /mnt", "cryptsetup close external")
              machine.send_monitor_command("device_del external")
              machine.wait_until_fails("test -b /dev/sda", timeout=timedelta(seconds=15))
              connect_drive()
              machine.succeed(connect, "mount /dev/mapper/external /mnt", f"{backup} {flags} --verify /mnt")

          def refuse_backup(reason):
              before = machine.succeed("sha256sum /dev/vdb")
              for command in [f"{backup} {flags} --verify", f"{restore} {flags} --confirm-plaintext"]:
                  refused = machine.fail(f"{command} /mnt")
                  assert reason in refused and "Restoring the original disk" not in refused, refused
              assert machine.succeed("sha256sum /dev/vdb") == before


          with subtest("Verification and restore refuse a backup directory on a different filesystem"):
              machine.succeed("mount -t tmpfs tmpfs /mnt/fde-backup")
              refuse_backup("mount identity")
              machine.succeed("umount /mnt/fde-backup")

          with subtest("A bind-mounted image cannot hide a damaged copy during verification or restore"):
              machine.succeed("cp /mnt/fde-backup/gpt.bin /run/gpt.bin", "truncate -s 0 /mnt/fde-backup/gpt.bin",
                              "mount --bind /run/gpt.bin /mnt/fde-backup/gpt.bin")
              refuse_backup("regular file on the backup filesystem: gpt.bin")
              machine.succeed("umount /mnt/fde-backup/gpt.bin", "cp /run/gpt.bin /mnt/fde-backup/gpt.bin")

          with subtest("Verification and restore must not follow a manifest symlink"):
              # Same filesystem: st_dev alone cannot catch this.
              machine.succeed("mv /mnt/fde-backup/manifest.json /mnt/manifest.json",
                              "ln -s ../manifest.json /mnt/fde-backup/manifest.json")
              refuse_backup("Too many levels of symbolic links: 'manifest.json'")
              machine.succeed("unlink /mnt/fde-backup/manifest.json", "mv /mnt/manifest.json /mnt/fde-backup/")

          with subtest("Unconfirmed or damaged backups must not change the target"):
              machine.succeed("dd if=/dev/zero of=/dev/vdb1 bs=1M count=256", "wipefs -a /dev/vdb2",
                              f"{unlock} | cryptsetup luksFormat -q --iter-time=10 /dev/vdb2 -")
              before = machine.succeed("sha256sum /dev/vdb")
              machine.fail(f"{restore} {flags} /mnt")
              machine.succeed("dd if=/mnt/fde-backup/esp.img of=/run/first bs=1 count=1",
                              "printf X | dd of=/mnt/fde-backup/esp.img bs=1 conv=notrunc")
              assert "manifest mismatch" in machine.fail(f"{restore} {flags} --confirm-plaintext /mnt")
              assert machine.succeed("sha256sum /dev/vdb") == before
              machine.succeed("dd if=/run/first of=/mnt/fde-backup/esp.img bs=1 conv=notrunc")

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
          with subtest("A failed swap flush must be retried even when zeroout already succeeded"):
              machine.succeed("printf X | dd of=/dev/vdb3 bs=1 conv=notrunc,fsync")
              fault = convert.replace("| ", "| env LD_PRELOAD=${cut} CUT=swap-flush ", 1) + " 2>&1"
              first = machine.fail(fault)
              assert "blkdiscard --zeroout /dev/vdb3" in first, first
              assert "injected swap flush EIO" in first and "Done." not in first, first
              machine.succeed("cmp -n 32M /dev/vdb3 /dev/zero")
              second = machine.fail(fault)
              assert "injected swap flush EIO" in second and "Done." not in second and "blkdiscard" not in second, second
              done = machine.succeed(convert)
              assert "Done." in done and "blkdiscard" not in done, done

          with subtest("Ctrl+C after activation and again during cleanup leaves no mapping and preserves swap"):
              fill_old_swap(1)
              before = machine.succeed("sha256sum /dev/vdb3")
              group = "setsid --wait env --default-signal=INT LD_PRELOAD=${cut} CUT=activate"
              refused = machine.fail(convert.replace("| ", f"| {group} ", 1) + " 2>&1")
              assert "interrupting activated mapping" in refused, refused
              machine.succeed("test -z \"$(ls -A /sys/class/block/vdb2/holders)\"")
              assert "interrupting supervisor during close" in refused and "blkdiscard" not in refused, refused
              assert machine.succeed("sha256sum /dev/vdb3") == before

          with subtest("A full clean-marked filesystem with inconsistent links must not authorize swap wiping"):
              machine.succeed(f"{unlock} | cryptsetup open /dev/vdb2 root",
                              "debugfs -w -R 'set_inode_field /data/message links_count 4' /dev/mapper/root",
                              "tune2fs -l /dev/mapper/root | grep 'Filesystem state: *clean'",
                              "cryptsetup close root")
              fill_old_swap(1)
              before = machine.succeed("sha256sum /dev/vdb3")
              refused = machine.fail(convert)
              assert "e2fsck -fn /dev/mapper/fde." in refused and "blkdiscard" not in refused, refused
              machine.succeed("test -z \"$(ls -A /sys/class/block/vdb2/holders)\"")
              assert machine.succeed("sha256sum /dev/vdb3") == before
              machine.succeed(f"{unlock} | cryptsetup open /dev/vdb2 root",
                              "debugfs -w -R 'set_inode_field /data/message links_count 1' /dev/mapper/root",
                              "cryptsetup close root", convert)
              check_encrypted()

          with subtest("One leftover plaintext sector fails the wipe gate and closes the mapping"):
              # Reinsert the ext4 superblock sector at its data-shift offset.
              sector = (496 << 11) + 2
              machine.succeed(f"{unlock} | cryptsetup open /dev/vdb2 root",
                              "dd if=/dev/mapper/root of=/run/clear skip=2 count=1",
                              "cryptsetup close root", f"dd if=/dev/vdb2 of=/run/saved skip={sector} count=1",
                              f"dd if=/run/clear of=/dev/vdb2 seek={sector} conv=notrunc,fsync")
              assert "unwiped" in machine.fail(convert)
              machine.succeed("test -z \"$(ls -A /sys/class/block/vdb2/holders)\"",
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
          password_prompt = "Please enter passphrase or recovery key for disk root"


          def enroll(pin, pcr="7", replace=False):
              wipe = "--wipe-slot=tpm2" if replace else ""
              machine.succeed(f"PASSWORD=testdisk NEWPIN={pin} systemd-cryptenroll {wipe} "
                              f"--tpm2-device=auto --tpm2-pcrs={pcr} --tpm2-with-pin=yes "
                              "--tpm2-argon2id-memory=64M --tpm2-argon2id-iterations=3 /dev/vdb2")


          def fallback(pin):
              # systemd can try the generic token and then the TPM plugin.
              # Never supply the passphrase to either of the PIN prompts.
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
              recovery = machine.succeed("PASSWORD=testdisk systemd-cryptenroll --recovery-key /dev/vdb2 2>/run/enroll.log").strip()
              assert recovery and recovery != "testdisk"
              enroll("7272")
              boot()
              answer(pin_prompt, "7272")
              installed_root("/dev/mapper/root")

          with subtest("Forgotten PIN: boot rescue media and prove an independent key before wiping only TPM slots"):
              # Select the installer disk for the next boot, as the firmware
              # boot menu would. No mounted root or PIN is available there.
              machine.succeed("mkdir -p /mnt", "mount /dev/disk/by-label/ESP /mnt", "mv /mnt/rescue /mnt/EFI",
                              "umount /mnt", "mv /boot/EFI /boot/installed")
              boot()
              machine.wait_for_unit("multi-user.target")
              machine.succeed("test ! -e /dev/mapper/root", "test -d /boot/EFI", "mount /dev/vdb1 /mnt",
                              "mv /mnt/installed /mnt/EFI", "umount /mnt", "mv /boot/EFI /boot/rescue")
              wipe = ("cryptsetup open --test-passphrase --disable-external-tokens /dev/vdb2 && "
                      "systemd-cryptenroll /dev/vdb2 --wipe-slot=tpm2")
              machine.fail(f"printf incorrect | {wipe}")
              assert "tpm2" in machine.succeed("systemd-cryptenroll /dev/vdb2")
              machine.succeed(f"{unlock} | {wipe}")
              assert "tpm2" not in machine.succeed("systemd-cryptenroll /dev/vdb2")

          with subtest("Both the passphrase and the generated recovery key still boot without a PIN"):
              for key in ("testdisk", recovery):
                  boot()
                  answer(password_prompt, key)
                  installed_root("/dev/mapper/root")

          with subtest("Re-enrol after rescue and boot with the new PIN"):
              enroll("8383", replace=True)
              boot()
              answer(pin_prompt, "8383")
              installed_root("/dev/mapper/root")

          with subtest("A deliberately different PCR 7 requires the passphrase"):
              enroll("8383", "7:sha256=" + "ab" * 32, replace=True)
              boot()
              fallback("8383")
              installed_root("/dev/mapper/root")

          with subtest("Replacing only the TPM slot restores PIN boot"):
              enroll("8383", replace=True)
              boot()
              answer(pin_prompt, "8383")
              installed_root("/dev/mapper/root")

          # Leave wrong guesses until last: the virtual TPM, like a real
          # one, can temporarily lock out even an otherwise correct PIN.
          with subtest("Wrong PINs still leave the passphrase available"):
              boot()
              answer(pin_prompt, "1111")
              fallback("1111")
              installed_root("/dev/mapper/root")
        ''
        + lib.optionalString (scenario == "refusals") ''
          def unchanged(command, reason):
              before = machine.succeed("sha256sum /dev/vdb")
              out = machine.fail(command)
              assert reason in out, out
              assert machine.succeed("sha256sum /dev/vdb") == before


          with subtest("An unrelated mapping and foreign swap contents refuse before any disk write"):
              machine.succeed("cryptsetup open --type plain --key-file /dev/zero /dev/vdc root")
              unchanged(convert, "already exists")
              machine.succeed("cryptsetup close root", "mkfs.ext4 -F /dev/vdb3")
              unchanged(convert, "unexpected signature")
              machine.succeed("wipefs -a /dev/vdb3", "mkswap /dev/vdb3", "swapon /dev/vdb3")
              unchanged(convert, "STOP:")
              machine.succeed("swapoff /dev/vdb3", "wipefs -a /dev/vdb3")

          with subtest("A failed low-level swap probe is not an empty signature list"):
              unchanged(f"export LD_PRELOAD=${cut} CUT=swap-error; {convert} 2>&1", "injected swap probe EIO")

          with subtest("A secondary LUKS2 header alongside clean ext4 must be preserved, not preened"):
              machine.succeed(f"{unlock} | cryptsetup luksFormat -q --iter-time=10 --luks2-metadata-size 4M /dev/vdc -",
                              "dd if=/dev/vdb2 of=/run/original bs=4K skip=1024 count=1",
                              "dd if=/dev/vdc of=/dev/vdb2 bs=4K skip=1024 seek=1024 count=1 conv=notrunc,fsync",
                              "test $(blkid -p -o value -s TYPE /dev/vdb2) = ext4",
                              "wipefs --output TYPE /dev/vdb2 | grep crypto_LUKS",
                              "tune2fs -l /dev/vdb2 | grep 'Filesystem state: *clean'", "e2fsck -fn /dev/vdb2",
                              "dd if=/dev/vdb2 of=/run/mixed bs=1M count=16")
              before = machine.succeed("sha256sum /dev/vdb")
              out = machine.fail(convert)
              assert "unexpected signatures" in out and "e2fsck" not in out, out
              work = out.splitlines()[0].split()[-1]
              machine.succeed(f"cmp /run/mixed {work}/before-inspection.raw")
              assert machine.succeed("sha256sum /dev/vdb") == before
              machine.succeed("dd if=/run/original of=/dev/vdb2 bs=4K seek=1024 conv=notrunc,fsync")

          with subtest("Logging failure, failed fsck and insufficient shrink do not reach encryption"):
              unchanged("ulimit -f 0; " + convert + " 2>&1", "logging failed")
              machine.succeed("debugfs -w -R 'set_inode_field /data/message block[0] 0' /dev/vdb2")
              swap_before = machine.succeed("sha256sum /dev/vdb3")
              refused = machine.fail(convert)
              assert "e2fsck exited" in refused and "resize2fs" not in refused, refused
              assert machine.succeed("sha256sum /dev/vdb3") == swap_before
              populate()
              swap_before = machine.succeed("sha256sum /dev/vdb3")
              refused = machine.fail(f"export LD_PRELOAD=${cut} CUT=short-shrink; {convert}")
              assert "did not shrink cleanly" in refused and "reencrypt" not in refused, refused
              machine.succeed("test $(blkid -p -o value -s TYPE /dev/vdb2) = ext4")
              assert machine.succeed("sha256sum /dev/vdb3") == swap_before

          with subtest("A real wipe write failure is fatal even when cryptsetup returns success"):
              populate()
              swap_before = machine.succeed("sha256sum /dev/vdb3")
              refused = machine.fail(f"export LD_PRELOAD=${cut} CUT=wipe-error; {convert}")
              assert "Failed to wipe unused data device area." in refused and "failed to wipe the plaintext copy" in refused, refused
              assert "exit=0" in refused and "cryptsetup open" not in refused, refused
              assert machine.succeed("sha256sum /dev/vdb3") == swap_before
              unchanged(convert, "unwiped")

          with subtest("An unexpected cipher refuses without altering the LUKS header"):
              machine.succeed(f"{unlock} | cryptsetup luksFormat -q --iter-time=10 --type luks2 "
                              "--uuid c1504f4b-ed19-5276-b995-04e2b4ff7841 --cipher aes-cbc-essiv:sha256 /dev/vdb2 -")
              unchanged(convert, "expected only aes-xts-plain64")

          with subtest("A stale but valid secondary header is preserved byte for byte before inspection"):
              machine.succeed("dd if=/dev/vdb2 of=/run/older bs=16K skip=1 count=1",
                              "cryptsetup config --label changed /dev/vdb2",
                              "dd if=/run/older of=/dev/vdb2 bs=16K seek=1 conv=notrunc,fsync",
                              "dd if=/dev/vdb2 of=/run/both bs=1M count=16")
              before = machine.succeed("sha256sum /dev/vdb")
              out = machine.fail(convert)
              assert "expected only aes-xts-plain64" in out, out
              work = out.splitlines()[0].split()[-1]
              machine.succeed(f"cmp /run/both {work}/before-inspection.raw")
              assert machine.succeed("sha256sum /dev/vdb") == before

          with subtest("Even a CRC-valid GPT with all the right GUIDs and sizes cannot overlap swap and root"):
              machine.succeed("${pkgs.python3}/bin/python3 ${./fde-overlap.py}", "blockdev --rereadpt /dev/vdb", "udevadm settle")
              unchanged(convert, "overlap")
        ''
        + lib.optionalString (scenario == "interruptions") ''
          def freeze(cut_at, length=16 << 20):
              # Isolate the foreground group so Ctrl+C reaches the Python
              # supervisor as well as cryptsetup, but not the test backdoor.
              fault = f"{cut_at}:{length}" if isinstance(cut_at, int) else cut_at
              group = f"setsid --wait env --default-signal=INT LD_PRELOAD=${cut} CUT={fault}"
              interrupted = convert.replace("| ", f"| {group} ", 1)
              machine.succeed("rm -f /run/cut /run/status",
                              f"(set +e; {interrupted}; echo $? > /run/status) > /run/convert.log 2>&1 < /dev/null &")
              machine.wait_until_succeeds("test -s /run/cut || test -s /run/status", timeout=timedelta(seconds=90))
              first_run = machine.succeed("cat /run/convert.log")
              print(first_run)
              pid, position, count = machine.succeed("cat /run/cut").split()
              tool = "resize2fs" if cut_at in ("grow", "shrink") else "cryptsetup"
              machine.succeed(f"grep -x {tool} /proc/{pid}/comm")
              if isinstance(cut_at, int):
                  assert (int(position), int(count)) == (cut_at, length)
              elif cut_at == "wipe-cut":
                  assert (int(position), int(count)) == (496 << 20, 1 << 20)
              return pid, first_run


          with subtest("Power loss before the first write of the normal final wipe"):
              freeze(496 << 20, 1 << 20)
              machine.crash()
              machine.wait_for_unit("multi-user.target")
              before = machine.succeed("sha256sum /dev/vdb")
              refused = machine.fail(convert)
              assert "final wipe" in refused and "restore the verified backup" in refused, refused
              assert "--resume-only" not in refused and "cryptsetup repair" not in refused
              assert machine.succeed("sha256sum /dev/vdb") == before

          with subtest("A second crash during the last repair's random wipe must never replay the damaged source"):
              populate()
              freeze(16 << 20)
              machine.crash()
              machine.wait_for_unit("multi-user.target")
              _, repairing = freeze("wipe-cut")
              assert "cryptsetup repair" in repairing
              machine.crash()
              machine.wait_for_unit("multi-user.target")
              before = machine.succeed("sha256sum /dev/vdb")
              refused = machine.fail(convert)
              assert "fingerprint mismatch" in refused and "cryptsetup repair" not in refused, refused
              assert machine.succeed("sha256sum /dev/vdb") == before

          with subtest("A cut after the plaintext shrink marks the old superblock dirty requires restore"):
              populate()
              freeze("shrink")
              machine.crash()
              machine.wait_for_unit("multi-user.target")
              machine.succeed("tune2fs -l /dev/vdb2 | grep 'Filesystem state: .*errors'",
                              "tune2fs -l /dev/vdb2 | grep 'Block count: *131072$'")
              before = machine.succeed("sha256sum /dev/vdb")
              refused = machine.fail(convert)
              assert "restore the verified backup" in refused and "e2fsck" not in refused, refused
              assert machine.succeed("sha256sum /dev/vdb") == before

          for event, offset in [("grow", "grow"), ("SIGINT", 256 << 20), ("power cut", 256 << 20),
                                ("last chunk", 16 << 20), ("short penultimate chunk", 32 << 20)]:
              with subtest(event):
                  length = 16 << 20
                  if event == "short penultimate chunk":
                      # Match precision's remainder modulo the data shift.
                      length = 949595267072 % (16 << 20)
                      flags, convert = layout((512 << 20) + length)
                  expected = populate()
                  if event == "SIGINT":
                      # An earlier run could have stopped after shrinking.
                      machine.succeed("e2fsck -fp /dev/vdb2", "resize2fs /dev/vdb2 458752K")
                  pid, first_run = freeze(offset, length)
                  if event == "SIGINT":
                      assert "resize2fs /dev/vdb2" not in first_run
                      group = machine.succeed(f"ps -o pgid= -p {pid}").strip()
                      machine.succeed(f"kill -INT -- -{group}", f"kill -CONT {pid}")
                      machine.wait_until_succeeds("test -s /run/status", timeout=timedelta(seconds=30))
                      machine.succeed("test $(cat /run/status) != 0")
                      machine.succeed("grep -q 'cryptsetup has exited' /run/convert.log", f"test ! -d /proc/{pid}")
                  else:
                      machine.crash()
                      machine.wait_for_unit("multi-user.target")
                  resumed = machine.succeed(convert)
                  print(resumed)
                  assert "--encrypt" not in resumed and "resize2fs /dev/vdb2" not in resumed
                  if event in ("power cut", "last chunk", "short penultimate chunk"):
                      assert "luksHeaderBackup" in resumed and "cryptsetup repair" in resumed
                      machine.succeed("cryptsetup isLuks /run/fde.*/before-resume.luks")
                  if event == "SIGINT":
                      assert "--resume-only" in resumed and "cryptsetup repair" not in resumed
                  if event == "grow":
                      assert "grow.conf" in resumed and "resize2fs /dev/mapper/fde." in resumed, resumed
                  check_encrypted()
        '';
    };
in {
  fde-restore = test "restore";
  fde-encrypt = test "encrypt";
  fde-interruptions = test "interruptions";
  fde-refusals = test "refusals";
  fde-tpm = test "tpm";
}
