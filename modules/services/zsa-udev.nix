# ZSA keyboards (Voyager, Moonlander, ErgoDox EZ, Planck EZ): flashing and Oryx's
# live training through Keymapp, for the user at the seat only.
#
# This replaces nixpkgs' hardware.keyboard.zsa, which installs ZSA's own
# 50-wally.rules. Its Voyager line,
#   SUBSYSTEMS=="usb", ATTRS{idVendor}=="3297", MODE:="0666"
# matches every device below a Voyager, its keyboard event and hidraw nodes
# included, and makes them world-readable and writable: any local user or
# service could read every keystroke, passwords too. `:=` makes that mode final,
# so no later rule can narrow it; the package has to go.
#
# These are the same rules with that one changed: the Voyager's USB device node
# itself, which Keymapp flashes the bootloader through, goes to the seat's user
# (uaccess), like ZSA's other keyboards. Its event nodes keep udev's defaults
# (root:input 0660).
#
# The file is 50-zsa.rules, not services.udev.extraRules (99-local.rules): the
# seat's ACLs are applied in 73-seat-late.rules, to devices already tagged
# uaccess, so a tag added at 99 would miss the event that plugs the keyboard in or
# resets it into its bootloader.
{pkgs, ...}: {
  services.udev.packages = [
    (pkgs.writeTextFile {
      name = "zsa-udev-rules";
      destination = "/lib/udev/rules.d/50-zsa.rules";
      text = ''
        # ErgoDox EZ Original / Shine / Glow (Teensy)
        ATTRS{idVendor}=="16c0", ATTRS{idProduct}=="04[789B]?", ENV{ID_MM_DEVICE_IGNORE}="1"
        ATTRS{idVendor}=="16c0", ATTRS{idProduct}=="04[789A]?", ENV{MTP_NO_PROBE}="1"
        SUBSYSTEMS=="usb", ATTRS{idVendor}=="16c0", ATTRS{idProduct}=="04[789ABCD]?", TAG+="uaccess"
        KERNEL=="ttyACM*", ATTRS{idVendor}=="16c0", ATTRS{idProduct}=="04[789B]?", TAG+="uaccess"

        # Moonlander and Planck EZ (STM32 bootloader)
        SUBSYSTEMS=="usb", ATTRS{idVendor}=="0483", ATTRS{idProduct}=="df11", TAG+="uaccess", SYMLINK+="stm32_dfu"

        # Voyager: its USB device node only
        SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="3297", TAG+="uaccess", SYMLINK+="ignition_dfu"

        # Oryx flashing and live training
        SUBSYSTEM=="hidraw", ATTRS{idVendor}=="16c0", TAG+="uaccess"
        SUBSYSTEM=="hidraw", ATTRS{idVendor}=="3297", TAG+="uaccess"
      '';
    })
  ];
}
