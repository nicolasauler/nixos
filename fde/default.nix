{pkgs}: let
  command = action:
    pkgs.writeShellApplication {
      name = "fde-${action}";
      runtimeInputs = with pkgs; [
        coreutils
        cryptsetup
        diffutils
        e2fsprogs
        gptfdisk
        partclone
        python3
        systemd
        util-linux
      ];
      inheritPath = false;
      text = ''
        export LC_ALL=C
        umask 077
        # Serialize the three commands, including their preflight checks. The
        # installer is offline: don't run other disk tools alongside them.
        exec 9>/run/fde.lock
        flock -n 9 || { echo 'Another FDE command is running.' >&2; exit 1; }
        work=$(mktemp -d /run/fde.XXXXXXXX)
        echo "Private working directory and log: $work"
        python3 -I -u ${./disk.py} ${action} "$work" "$@" 2>&1 | tee -i "$work/steps.log"
      '';
    };
in {
  fde-backup = command "backup";
  fde-restore = command "restore";
  fde-encrypt = command "encrypt";
}
