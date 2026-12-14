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

    1. Unlock your prepared external LUKS drive and mount its filesystem
       at /mnt. Run fde-backup /mnt. Unmount, close, unplug, reconnect,
       unlock and mount it again. Run fde-backup --verify /mnt. Only after
       success, unmount, close and disconnect the backup drive.
    2. Before conversion, install a boot generation that unlocks the disk
       by PARTUUID and mounts /dev/mapper/root. Boot this USB again.
    3. Run fde-encrypt. Enter the saved disk passphrase when prompted.
       On interruption boot this USB and run the same command again.
       Don't boot the installed system until it reports success. The log
       and any pre-repair header are private and volatile under /run;
       save them on encrypted storage before rebooting if needed.
    4. Boot repair: cryptsetup open /dev/nvme0n1p2 root
       mount /dev/mapper/root /mnt && mount /dev/nvme0n1p1 /mnt/boot
       nixos-enter -c 'NIXOS_INSTALL_BOOTLOADER=1 /nix/var/nix/profiles/system/bin/switch-to-configuration boot'
       umount -R /mnt && cryptsetup close root
    5. Last resort, with the backup drive mounted as in step 1 and the
       original GPT still identifiable: fde-restore --confirm-plaintext /mnt
       This overwrites the disk, loses later changes and restores PLAINTEXT.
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
