# Firefox rewrites its session file every 15 s and keeps only that file and one
# backup, so a session that goes bad (on 2026-12-28 the window dropped to a single
# tab) overwrites the good copy within seconds. This keeps a rolling day of copies
# in ~/.local/state/firefox-sessions/<profile>/, one every 10 minutes when it
# changed. To restore one: close Firefox, copy the snapshot over
# <profile>/sessionstore.jsonlz4, and start Firefox again ("Open previous windows
# and tabs" brings it back).
{
  lib,
  pkgs,
  ...
}: let
  snapshot = pkgs.writeShellApplication {
    name = "firefox-session-snapshot";
    runtimeInputs = [pkgs.coreutils pkgs.diffutils pkgs.findutils];
    text = ''
      keep=144 # a day at one copy every 10 minutes
      state=''${XDG_STATE_HOME:-$HOME/.local/state}/firefox-sessions
      for profile in "$HOME"/.mozilla/firefox/*/; do
        # recovery.jsonlz4 while Firefox runs; sessionstore.jsonlz4 after it closed
        live=$profile/sessionstore-backups/recovery.jsonlz4
        [[ -f $live ]] || live=$profile/sessionstore.jsonlz4
        [[ -f $live ]] || continue
        dir=$state/$(basename "$profile")
        mkdir -p "$dir"
        newest=$(find "$dir" -name '*.jsonlz4' | sort | tail -n 1)
        if [[ -n $newest ]] && cmp -s "$live" "$newest"; then continue; fi
        cp "$live" "$dir/$(date +%Y%m%d-%H%M%S).jsonlz4"
        find "$dir" -name '*.jsonlz4' | sort | head -n -"$keep" | xargs -r rm --
      done
    '';
  };
in {
  systemd.user.services.firefox-session-snapshot = {
    Unit.Description = "Copy Firefox's session file";
    Service = {
      Type = "oneshot";
      ExecStart = lib.getExe snapshot;
    };
  };
  systemd.user.timers.firefox-session-snapshot = {
    Unit.Description = "Copy Firefox's session file every 10 minutes";
    Timer.OnCalendar = "*:0/10";
    Install.WantedBy = ["timers.target"];
  };
}
