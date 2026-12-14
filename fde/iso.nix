{
  nixpkgs,
  system,
  tools,
}: let
  instructions = ''
    Offline disk rescue • precision defaults • run as root on AC power

    Check lsblk -o NAME,SIZE,FSTYPE,PARTUUID,MOUNTPOINTS. Leave the entire
    internal disk unmounted; disable swap and close any mappings on it.
    Don't run other disk tools at the same time. The keyboard is br-abnt2.

    1. Unlock your external LUKS drive (one full-length aes-xts-plain64
       target, no pending reencryption or key rotation). Mount its ext4
       filesystem at /mnt. It must have an internal journal; an external
       journal can expose file data. Keep all images and manifest.json on
       this filesystem, without symlinks or mounts from other drives.
       Run fde-backup /mnt. Unmount, close, unplug, reconnect, unlock and
       mount it again. Run fde-backup --verify /mnt. Only after
       success, unmount, close and disconnect the backup drive.
    2. Before conversion, install a boot generation that unlocks the disk
       by PARTUUID and mounts /dev/mapper/root. Write down its number.
       Keep this USB stick FIRST in the BIOS boot order for the entire
       conversion so even a restart after a power cut boots rescue.
    3. Run fde-encrypt. Enter the saved disk passphrase when prompted.
       After interruption boot this USB and rerun fde-encrypt. Until it
       succeeds, NEVER boot the installed system or run cryptsetup open on
       root, not even read-only. Automatic recovery can bypass the
       fingerprint check and overwrite good data. On a fingerprint mismatch,
       interrupted final wipe, mixed signatures or dirty plaintext,
       DO NOT REPAIR OR RETRY. Restore the verified backup.
       The log and any pre-repair header are private and volatile under
       /run; save them on encrypted storage before rebooting if needed.
    4. Only after fde-encrypt reports completion, put the internal disk
       first again in the BIOS. If boot counting selects an older generation
       after three failed boots, pick the encryption-day generation by hand:
       the older ones cannot open the encrypted root.
       Boot repair (only after fde-encrypt succeeds):
       cryptsetup open /dev/nvme0n1p2 root
       mount /dev/mapper/root /mnt && mount /dev/nvme0n1p1 /mnt/boot
       nixos-enter -c 'NIXOS_INSTALL_BOOTLOADER=1 /nix/var/nix/profiles/system/bin/switch-to-configuration boot'
       umount -R /mnt && cryptsetup close root
    5. Last resort, with the backup drive mounted as in step 1 and the
       original GPT still identifiable: fde-restore --confirm-plaintext /mnt
       This overwrites the disk, loses later changes and restores PLAINTEXT.

    PIN recovery (not a disk restore)
    A mistyped PIN prompts again. Many guesses can lock the TPM temporarily;
    the passphrase still works. Don't keep guessing. A known firmware/dbx
    change may cause two PIN prompts and then passphrase fallback.

    Forgotten PIN: this USB is unsigned. Use the BIOS password to disable
    Secure Boot temporarily if needed. From this USB, check lsblk as above.
    Prove the passphrase or recovery key BEFORE wiping only the TPM slots;
    the wipe command alone will not ask for it. Run together:
      dev=/dev/disk/by-partuuid/28407dda-619e-4aa0-9a0b-388725f551b8
      cryptsetup open --test-passphrase --disable-external-tokens "$dev" &&
        systemd-cryptenroll "$dev" --wipe-slot=tpm2
    Remove USB. Restore Secure Boot in BIOS first. Boot using the passphrase
    or recovery key. After rescue or a known PCR change, verify bootctl status
    and re-enrol on the installed system (never after an unexplained change):
      sudo systemd-cryptenroll /dev/nvme0n1p2 --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 --tpm2-with-pin=yes
    Test the new PIN and refresh the encrypted off-disk header backup.
  '';
in
  (nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [
      "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
      ({pkgs, ...}: {
        console.keyMap = "br-abnt2";
        environment.systemPackages = builtins.attrValues tools ++ (with pkgs; [cryptsetup e2fsprogs gptfdisk partclone zstd sbctl]);
        systemd.tmpfiles.rules = ["L /root/README - - - - ${pkgs.writeText "rescue-instructions" instructions}"];
      })
    ];
  }).config.system.build.isoImage
