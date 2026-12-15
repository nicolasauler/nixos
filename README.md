# nixos

NixOS configs for three machines, plus the CI that keeps them from rotting.

This repository restarted on 2026-12-13 from a clean snapshot. Its earlier
history, pull requests and CI runs live in a private archive,
`nicolasauler/nixos-history`. Comments here cite its pull requests as
`nixos-history#N` and its CI runs by id.

| flake attr | what it is | `nh` | in CI |
|---|---|---|---|
| `precision` | Meteor Lake laptop, the daily driver | yes | evaluated |
| `notebook` | Intel laptop. Note its `hostName` is `nixos`, not `notebook` | **no** | evaluated |
| `desktop` | AMD workstation | yes | **not** — see below |

```
nixos-rebuild switch --sudo --flake .#<attr>   # works everywhere
nh os switch -a                          # only where the table says yes
```

The flake attr is what you pass to `--flake`, and it is not always the machine's
hostname — see `notebook` above. Keep `--sudo` rather than running the command
under sudo: it evaluates as you, and precision and desktop fetch private inputs
with your SSH key, which root does not have.

Desktop's scheduled cleanup uses only `programs.nh.clean`: weekly, with
`--keep-since 7d --keep 10`. Leave `nix.gc.automatic` disabled to avoid competing
cleanup policies.

## Fresh clone, in order

The first step is not optional: the pre-commit hook below runs `alejandra`, which
comes from the flake's devShell and is in no host's `systemPackages`, so skipping it
makes every commit fail.

```
direnv allow                     # loads .envrc -> `use flake` -> the devShell
curl -LO https://github.com/pre-commit/pre-commit/releases/download/v4.0.1/pre-commit-4.0.1.pyz
python pre-commit-4.0.1.pyz install
```

The devShell provides `alejandra`, `python3`, `actionlint` and `cachix`, and arms
the `nicnixos` binary cache for commands run inside it. Read the push warning in
`flake.nix` before using `cachix` — pushing the wrong closure publishes secrets to
a public cache.

`precision` and `desktop` also import `nixos-private`, a private flake input
holding the host config that stays out of this public repo, so building either
needs read access to it. Its README has precision's one-time setup.

## Starting a session

Log in on tty1 and Hyprland starts: the login profile runs `exec start-hyprland`
there (`modules/programs/hyprland/session.nix`), on all three machines. Quitting
Hyprland (Super+Shift+E) logs you out back to the tty1 login prompt.
This pinned Hyprland can crash during cleanup (observed in the VM), after stopping
the session; its launcher may then restart it in safe mode. If that happens,
switch to tty2, save work, and run `loginctl terminate-user "$USER"` to end all
your sessions. `coredumpctl list | grep Hyprland` shows the crash.

For a plain shell, use another console: Ctrl+Alt+F2 (or F3…F6) and log in there.
Only tty1 starts Hyprland, and only when no Hyprland of yours is already running,
so a broken session never locks you out. `start-hyprland` by hand still works
from any of them.

`start-hyprland` is Hyprland's own launcher: after a crash it restarts Hyprland
in safe mode, locked if the screen was locked (`lockedCrash`). Safe mode uses
Hyprland's own target management because it bypasses the Home Manager config.
We leave that native behavior enabled, as on main before this change.

Normal sessions retain Home Manager's default systemd integration: import the
environment, then stop and start `hyprland-session.target`. That rechecks
hypridle's `WAYLAND_DISPLAY` condition after import even if Hyprland's native
target start won its asynchronous import/start race. The trade-off is one
session-service restart at login, not removal of duplicate startup. The target
pulls in `graphical-session.target` and its services (the polkit agent everywhere,
hypridle and cliphist on desktop and precision, talkd and the foot pedal on
precision). Shutdown hooks stop the target on normal exit. There is no display
manager and no UWSM.

`nix build .#checks.x86_64-linux.hyprland-session` boots a VM that checks the tty1
start, the recovery from a late environment import, the shutdown, and that tty2
stays a shell; it doesn't crash Hyprland or exercise the locked restart. See
"Checks".

## Keyboard troubleshooting

Keymapp uses the stock nixpkgs package. The old patchelf 0.19.2 workaround was
removed after nixpkgs returned to 0.15.2 and stock Keymapp passed a GUI startup
check; its version guard must not keep blocking host rebuilds.

For a wired EK68, `can't read configurations, error -71` is a
[USB protocol/enumeration failure](https://docs.kernel.org/driver-api/usb/error-codes.html),
before input remapping. Try a known-good USB data cable and another direct
motherboard port, without a hub. ZSA's vendor-specific udev permissions do not
match the EK68. A rebuild that fails during evaluation activates no new settings.

## Desktop lockouts

NVIDIA monitor power-off disconnected Hyprland's Wayland clients while the
session was locked, leaving the dead-locker screen. Hyprlock's first abort was a
lost Wayland connection, not a PAM failure. This matches
[Hyprland's open DPMS regression](https://github.com/hyprwm/Hyprland/discussions/16840).

Desktop now keeps the five-minute password lock and black background, but no
longer powers monitors off automatically. This is a workaround, not a graphics
driver fix; laptop DPMS and suspend timers are unchanged.

Home Manager uses the compositor and portal selected by NixOS, rather than
installing a competing nixpkgs version ahead of them in `PATH`.

Apply with `nixos-rebuild switch --sudo --flake .#desktop`, then restart
`hypridle.service` with `systemctl --user restart hypridle.service`. Save your work
and log out/in to use the aligned compositor package. Hardware DPMS must be
tested in a disposable session before restoring automatic monitor power-off.

## precision microphone keys

`talkd` handles the Voyager's **F13**: hold to invert the default microphone's
mute, release to restore, or tap under 250 ms to latch until the next press.
**F14** is a separate, ordinary default-input mute toggle through `wpctl`; it
does not send a command to talkd or change the speaker output.

Use F14 before starting an F13 hold/latch cycle to establish the baseline:
muted gives hold-to-talk; unmuted gives hold-to-mute. Each F14 press uses the
current default input, including a newly selected headset. F14 is disabled
while the screen is locked; an existing F13 cycle can still finish. If the
cycle's microphone goes away mid-cycle (a headset dropping, PipeWire
restarting), talkd sets it back to the baseline when it returns, also across
a talkd restart.

The accepted Oryx revision **JqpmQ/EeKlbD** assigns F13 to base top-right
(formerly Caps Word). F14 is **hold Enter, press AltGr**; the owner chose this
instead of Tab+top-right, which falls through to F13. The symbol layer also has
F13 on minus and F15–F17 on slash/period/comma; F1–F12 are unchanged.
Changing or switching this Nix configuration does not flash the keyboard.
`talkd status` inspects the audio/lock setup without changing it.

## Desktop status bar

All three desktop hosts share `modules/programs/waybar/waybar.nix` and its
Gruvbox stylesheet; laptop homes append the battery module.

The package is nixpkgs' Waybar. Hyprland drops an event-socket client once 64
events queue up behind it; while busy terminals animate their titles, a stall
of about three seconds is enough. Before 0.16.0, Waybar never reconnected, so
workspaces and the window title froze until a restart, and this repo built a
fork that did
([`nicolasauler/Waybar` `hyprland-ipc-reconnect`](https://github.com/nicolasauler/Waybar/tree/hyprland-ipc-reconnect)).
Waybar 0.16.0 reconnects on its own, so the bar runs it stock. Two
hyprland/workspaces fixes from that fork are not upstream yet: keeping the
workspaces shown when Hyprland doesn't answer a refresh, and stopping a
destroyed workspace from coming back while its creation is still queued
(Alexays/Waybar#5408).

Workspaces and the focused window's title sit on the left. Everything else is
right-aligned on one line: the hardware block (CPU, per-CPU strip, RAM, disk,
then precision's sensors or desktop's GPU), then microphone, output volume,
network, clock, tray and, on laptops, battery. Text is bold 15px InconsolataGo
Nerd Font Mono (Alacritty's family, registered with fontconfig on every host):
blue labels, white values and a purple clock, date and time alike, in a 24px
bar. Network text is capped at 26 characters and the click-to-toggle date is
short. With those longest strings, ten workspaces and two tray icons,
precision's right-aligned modules need about 1640px, so its 1920px and 2160px
screens fit: the window title and network name shorten with `…` as needed
before anything would clip. Desktop's 1080px portrait bar fits only with both
at `…`, an empty tray and the CPU's GHz figure moved to a tooltip; a tray icon
would push the clock's end off. Notebook's portrait monitor still cuts off the
right side. Nothing hides behind hover drawers:

- CPU: overall utilization, **load** = 1-minute load average (tasks running,
  waiting for a CPU or blocked on disk; not utilization and not divided by the
  CPU count, so compare it with the 22 logical CPUs), and average reported
  GHz, which desktop shows only in the per-CPU strip's tooltip. These help
  distinguish a busy build, a serial phase and reduced clocks.
  The overall figure is native Waybar's, which adds guest (VM) time on top of
  the user/nice time that already contains it: while virtual machines run, it
  can read higher than the per-CPU strip.
- Per-logical-CPU usage: one `▁`–`█` bar per observed CPU, all on one line;
  the tooltip gives the average reported clock, computed as the CPU widget's
  GHz, then each bar's actual `cpuN` and exact percentage. More CPUs
  lengthen the strip, never the bar's height. `waybar-cores` samples
  `/proc/stat` and `/proc/cpuinfo` every two seconds, handles hotplug by ID,
  excludes guest double-counting and idle/iowait, and shows `?` for an invalid
  or unestablished delta rather than fake idle time. It is a std-only Rust
  Waybar child, not a service or per-update shell command.
- RAM: used/total GiB continuously; available RAM and swap remain in the
  tooltip. Click CPU, the strip or RAM for htop.
- Root filesystem: used percentage and available bytes continuously. The
  85%/95% thresholds change color, not visibility.
- On precision: the identified coretemp package sensor and NVMe controller 0
  composite temperature. Their stable device paths resolve the changing
  `hwmonN` child at startup/reload. A path missing at startup/reload disables
  that widget rather than falling back to an unrelated ACPI zone. If an
  already-selected path disappears later, the native widget can retain its
  last reading until reload. Other hosts' sensor paths are not guessed.
  UI warning/critical thresholds are 90/100°C for CPU and 70/80°C for NVMe,
  not claims about hardware shutdown limits.
- On desktop: **GPU** utilization, sampled every 2 s by a long-running
  `nvidia-smi` per bar, with the GPU's temperature in its tooltip. A line that
  is not a reading, or no line for 10 s, shows `?` until readings resume;
  `nvidia-smi` exiting shows `?` until Waybar starts it again 10 s later. The
  widget's script owns `nvidia-smi`, so a Waybar reload or crash ends it too.
  The per-CPU strip's tooltip starts with the CPU (k10temp Tctl) and SSD (NVMe
  controller 0 composite) temperatures, read every 10 s on a thread of its own
  so a stuck read never holds up the strip. Each read finds the `hwmonN` child
  of the same stable device paths again, so no reload is needed; a reading
  that fails or finds two candidates shows `n/a`, as does every reading of a
  batch that started over 30 s ago.

Network shows the interface and the Wi-Fi network, or the interface and `wired`;
both addresses stay in its tooltip. With both connected, it shows the one
carrying the default route (normally the wired link). The clock reads
day/month; hovering shows the whole year with today highlighted, a click
toggles the full date, right click switches between year and month, and
scrolling moves through them. Laptop
battery warnings start at 20% and become critical at 10%. Battery estimates
remain in its tooltip. Only desktop polls a GPU; there is no
fan/SMM probing, per-module rainbow or blinking. Reload Waybar if a driver
re-enumerates its sensor paths.

The microphone indicator is read-only:

- **MIC MUTED**: the current default input is muted.
- **MIC LIVE**: that input is unmuted, not proof that an application is recording.
- **MIC ?**: the default input or its mute state is unavailable/synchronizing.

`talkd waybar` supplies newline-delimited JSON using the same PipeWire
Route/Props reader as F13. It starts unknown, updates on events, and reconnects
after server loss without retaining a stale muted label. It never opens input
devices, changes mute/volume, queries the compositor, writes restoration state
or sends notifications. It runs only as a Waybar child, not another systemd
service. Device text is escaped by Waybar, and clicking/scrolling this indicator
does nothing.

The bar follows the **default input**, not an active talkd cycle. If the default
changes during an F13 hold/latch, that cycle stays on its original microphone.
On precision, F14 remains the explicit baseline toggle before starting a cycle.
The other hosts get the indicator without talkd's keyboard controls, so their
tooltip does not mention F13 or F14.

Output volume uses the native WirePlumber module: scroll adjusts it, click opens
pavucontrol. Unlike the microphone stream, the native output widget does not
reconnect after a PipeWire restart; reload Waybar then. Also reload after
installing a changed bar configuration (Hyprland owns its launch):

```nu
pkill --signal USR2 waybar
```

This reloads the bar; `Super+B` only hides/shows it. A reload keeps the running
Waybar binary, so a changed Waybar package needs a restart. Waybar itself hosts
the tray's StatusNotifierWatcher, and both a reload and a restart replace it:
apps that do not register again (Slack and 1Password here; nm-applet does)
lose their tray icon until they are restarted.

## precision keyboard reference

Open **Super+D**, search **Voyager Keyboard Reference**, then search a function,
key or alias such as `caps`, `F11`, `click`, `underscore` or `mirror`.
The Rofi view shows the physical hold/tap recipe and layer. Escape closes it;
Enter closes it when a result is selected. Neither executes an action, and
accepting a row emits no row text. Auto-select is disabled so a single match
stays visible. Symbol searches, including a literal `-`, are not negation filters.

`voyager-help` reads the connected Voyager's USB **layout/revision and product**
metadata, then generates the reference from that exact Oryx revision—not the
latest saved layout. It reads no input events or raw-HID devices and runs only
when opened. There is no hand-maintained list of user key positions.

The first lookup of a revision needs network access. Its validated Oryx response
is cached in `$XDG_CACHE_HOME/voyager-help/` (normally `~/.cache/voyager-help/`);
subsequent lookups of that revision work offline. A changed revision selects its
own cache. Missing, malformed or ambiguous keyboard identities, or an unavailable
exact revision, produce an error rather than silently showing an older map.

Recipes start from base with no held keys or latches. The generator follows
momentary/move/toggle/default layer actions, whole-key precedence and held-key
collisions. It describes tap/hold/double-tap/tap-hold actions and derives Shift
symbols for the configured `us / altgr-intl` host layout. Coordinates identify
physical positions even when base labels are repeated. Unknown actions/macros
remain explicit; the bounded route search reports unresolved routes, not guesses.
Friendly action names, search aliases and precision's F13/F14 host meanings live
in the helper, but ordinary key positions and layer paths come from Oryx.
Oryx custom labels such as “Prev Tab” are searchable aliases, not assumed
executable semantics.

Custom builds from `firmware/voyager` keep the Oryx serial and add
`Voyager nic-swap-v1:<source fingerprint>` as the USB product. The same Nix
derivation produces a reference profile, embedded in the matching helper.
It binds the layout/revision, source pins and bytes, layer parameters and
Voyager geometry. Selecting profile metadata does not build the firmware.

For a recognized custom build, the helper applies Swap Hands before layer
lookup and shows normal and mirrored recipes. It tracks physical holds and
their mapped press positions to avoid recommending QMK cache collisions.
Mirror/nav pedal routes require the matching daemon. Releasing only mirror
preserves unrelated keyboard layers; ambiguous combined-pedal release paths
are not used when separate/coalesced releases could produce different layers.

Stock `Voyager` product metadata keeps the ordinary Oryx interpretation. Unknown
custom products or mismatched serial/profile data are refused rather than
silently interpreted as stock. **This is source identification, not hardware
attestation:** a device can copy descriptors, and an unmarked custom build can
still look stock. Arbitrary new C behavior also needs an updated semantic model.

## precision under heavy builds

Several Rust builds at once (agents each running `dev clippy`, `dev up` or
`dev test`, at about 20 GiB apiece) used to fill all 62 GiB and freeze the desktop.
Two limits now keep RAM for it:

- Nix builds share one cap: `nix-daemon.service` may use 50 GiB, which leaves about
  12 GiB for the desktop with Slack and Firefox open. At the cap the kernel OOM-kills
  processes inside it, usually a compiler, instead of swapping. systemd does not
  stop the rest of the unit on top of that, but which build loses is the kernel's
  choice.
- `dev test` compiles with cargo in the agent's own shell, outside that cap, so
  earlyoom backs it up. When available memory falls below about 3 GiB it kills the
  largest process by memory, system-wide: compilers, linkers and cargo count 3 GiB
  bigger, Firefox, Slack and the agents 3 GiB smaller. These are biases, not tiers:
  other work can be killed even while builds run. Hyprland, Xwayland, Waybar,
  alacritty and zellij themselves are excluded. `journalctl -u earlyoom` names each
  kill. earlyoom 1.9.0 needs upstream's fix for `--avoid` under `--sort-by-rss`, so
  precision builds it with that patch. Once nixpkgs ships a newer earlyoom,
  evaluation fails until the patch is dropped and the sizes above rechecked.

A killed build fails and needs a rerun. Both limits apply on switch, no reboot
needed.

## SSH between desktop and precision

Each machine takes SSH from the other over the tailnet, and from nothing else. Both
directions have the same three gates, and a login must pass all of them:

1. **Firewall:** nftables accepts port 22 on `tailscale0` from the other machine's
   two tailnet addresses and drops it from everywhere else. Both hosts use NixOS's
   nftables firewall, whose own table drops the packet even after tailscaled's
   rules accept it, and `services.openssh.openFirewall = false`, because NixOS
   emits globally allowed ports before `extraInputRules`.
2. **sshd's `AllowUsers`:** `nic`, from those addresses only. Evaluation refuses a
   host where it is unset.
3. **Key and password:** `AuthenticationMethods = "publickey,password"` requires
   the other machine's key and then nic's account password; neither alone logs in.
   Keys come only from the config (`authorizedKeysInHomedir = false`), and root
   login is off.

- **desktop → precision:** `ssh precision`, with desktop's `~/.ssh/id_ed25519.pub`
  (also its commit signing key).
- **precision → desktop:** `ssh desktop`, with precision's `~/.ssh/id_ed25519.pub`.
  fail2ban bans precision's address after ten failed passwords in ten minutes,
  for ten minutes and longer on each repeat.

Tailscale's own SSH server is off on both (`tailscale set --ssh=false`, stated in
the config because it is a setting tailscaled keeps): it would answer port 22 on
the tailnet past all three gates.

The key's passphrase unlocks the key locally; it is not nic's account password.
Before switching a machine to this policy, make sure nic's password works on it
(`sudo -k; sudo true` asks for it). Then switch it at its own console, not over
SSH: a session to the machine being switched can close under you. If it ran
through Tailscale's SSH, turning that off closes it, and on desktop a fail2ban
ban drops the banned address's open connections too.

```sh
nixos-rebuild switch --sudo --flake /home/nic/nixos#<host>
```

One machine at a time: desktop first, then from precision open a fresh
connection with `ssh -S none desktop`, which must ask for the password after the
key. Then precision, and test `ssh -S none precision` from desktop.

Then reboot each machine. A switch changes account groups for new logins only,
keeps the device nodes udev created under the old ZSA rule until they are
re-enumerated, and leaves open file descriptors open; a reboot clears all three.

Both keys are in the host configs here. The tailnet addresses, the tailnet names
and the host-key pins are in `nixos-private`: each machine pins the other's
ed25519 host key and its post-quantum ML-DSA-44+Ed25519 key (OpenSSH 10.6 offers
it by default). If a machine gets a new key, update the
authorized key in the other one's config and its entry in
`modules/programs/git/git.nix` for signature verification. If either machine re-registers with
Tailscale and gets new addresses (`tailscale status`), or the tailnet is renamed,
update `nixos-private`: both hosts' `AllowUsers` and firewall rules, and the
`hostNames` of both pins.

## Git signing and editor

Git signs commits and tags with `~/.ssh/id_ed25519.pub` through Home Manager's
SSH signing support. `~/.ssh/allowed_signers` trusts the two workstation public
keys for the same wildcard principals as before; jj also uses this file.
The keys are stored in this repo rather than fetched from GitHub at evaluation.

Neovim uses the native Nixvim LSP configuration and lazydev for Lua development.
Kotlin keeps `kotlin-language-server` until the pinned nixpkgs packages JetBrains'
replacement. Gitsigns' `<leader>hu` now uses upstream's replacement: it toggles
staging of the hunk **under the cursor**, like `<leader>hs`, rather than undoing
the last stage anywhere in the file. `]c` and `[c` still move between hunks.

## Security baseline

On both machines, code running as nic is not root without sudo's password, and
sudo is sudo-rs, which only wheel may execute (`modules/system/baseline.nix`). It
keeps sudo's 5-minute password cache; its prompt shows asterisks, and `su` is
sudo-rs's `su` too.

- nic is not a Nix trusted user. The repo's cache (`nicnixos`) is a trusted
  substituter instead, so the devShell's cache keeps working. Copying unsigned,
  non-content-addressed store paths built elsewhere to a machine (`nix copy --to`)
  needs root there now.
- desktop: no passwordless sudo rules, and nic is not in the `docker` group (`sudo
  docker`, or rootless podman). A container port binds 127.0.0.1 unless it names
  another address. Nothing on desktop needs nic in `input`/`uinput`.
- precision keeps nic in `input`/`uinput`: talkd and the foot pedal need them, so
  nic's processes can read and inject keystrokes there.

Also on both: LLMNR is off, and ZSA keyboards get flashing and live-training
access for the seat's user only (`modules/services/zsa-udev.nix`) instead of
nixpkgs' world-writable rule. On precision, PostgreSQL (major version 18, pinned)
listens on localhost only, with `peer` logins on its socket and passwords over
TCP; the fingerprint reader is off (`local.fingerprint.enable`); and printer
discovery is off, see below.

`modules/system/baseline.nix` adds, on both: no kernel-command-line editor at the
boot menu, and boot counting (a new generation that doesn't get through early
boot, to `basic.target`, three times is skipped for the newest entry that still
has tries left or once booted; a session that fails later isn't caught); time
from chrony over NTS (authenticated NTP);
fwupd, which installs nothing by itself (`fwupdmgr update` asks for an update,
`fwupdmgr security` reports); KSPP sysctls NixOS doesn't set (no ICMP redirects
on any interface, no unprivileged line-discipline autoloading, stricter FIFO and
file protections in sticky directories); and no kexec or hibernation. desktop's
firewall also filters forwarded traffic: only its container bridges may open new
connections through it. Docker already filtered its containers' traffic, but
transit between the LAN and the tailnet went unfiltered. Its ESP is owner-only,
as precision's.

desktop sends its DNS lookups over TLS to Quad9, and its containers' too unless a
container names its own DNS server (`modules/system/encrypted-dns.nix`;
`tests/encrypted-dns.nix` shows the containers' path). NetworkManager no longer hands resolved the router's server,
and mDNS is off. Names only the LAN knows, like the router's own, don't resolve
there, and a network that blocks TCP 853 has no DNS at all; Tailscale's names
still resolve. precision keeps the network's DNS, because hotel and airport
logins need it. Its Wi-Fi instead uses a made-up MAC address per network name
(SSID), the same one on every visit, which makes the laptop harder to recognise
across networks. To give one network the real address:
`nmcli connection modify "<name>" 802-11-wireless.cloned-mac-address permanent`.

Neither root filesystem is encrypted yet. Both machines' swap is, with a new key
at each boot. Switch to it with `nh os boot` and a reboot, not `nh os switch`: a
live switch has to turn the old swap off first, and carries on if that fails.
What the old plaintext swap held stays on the partition until encrypted swap
overwrites it; protecting data at rest is the disk-encryption project's job.

## Secrets for programs

Both machines run oo7, the freedesktop Secret Service, which Fedora 45 made the default
in place of gnome-keyring (`modules/system/secret-service.nix`). Programs that use
libsecret, `secret-tool` included, keep their secrets in
`~/.local/share/keyrings/v1/login.keyring`. The file is encrypted with your login
password. Logging in on a tty unlocks it, and `passwd` re-encrypts it with the new
password. It is not an SSH agent: Home Manager's ssh-agent keeps `SSH_AUTH_SOCK`.
It starts at your next login after switching to it. `oo7-cli list` prints every item
with its secret.

oo7 is patched here. As released, it accepts any password for a keyring that holds
nothing yet, and an empty answer to one of its prompts makes it store in the clear.
Here a prompt only opens a keyring that already holds something, with that keyring's
own password, and never stores in the clear; only your login gives a new keyring its
password. While the keyring is locked (oo7 restarted, or a program locked it),
programs may find nothing or fail. `oo7-cli unlock` opens it, asking for the password
in a dialog (in the terminal on a text console); for a keyring that holds nothing yet
it refuses every answer, so log out and back in instead.

Every program running as you can use the keyring while it is unlocked: read every
secret, or rewrite the keyring file. The patch is about what you are asked, not about
what such a program can do. It doesn't cover:

- a password you set on purpose: `oo7-cli change-secret` takes whatever you type, so
  after a typo the next login can't unlock the keyring (run the recovery below again);
- `oo7-cli`'s `--keyring` mode, which edits a keyring file itself, past the daemon:
  don't point it at the login keyring;
- two races in oo7 0.7.3. A secret a program stores while `passwd` re-encrypts the
  keyring can be lost. A retry right after cancelling a dialog can wait for nothing:
  `systemctl --user restart oo7-daemon`, then log out and back in.

oo7 also refuses to start while gnome-keyring's old files (`*.keyring`, hidden ones
included) are in `~/.local/share/keyrings`: it would migrate one kept for an empty
password in the clear. Move them out of that folder first.

If the keyring no longer opens at login, it is still on your old password. That
happens after `sudo passwd nic` (which doesn't know the old password), after a
`passwd` while oo7 wasn't running, or after changing an expired password at login.
Run `oo7-cli unlock` and give the old password, then `oo7-cli change-secret` and give
your login password. Under Hyprland both ask in a dialog, on a text console in the
terminal.

## Printing on precision

CUPS runs on demand and prints to network printers it finds over mDNS, but that
discovery is off by default: it means Avahi listening on every network the laptop
joins, where anyone can announce a printer. Turn it on for the session that
needs it, and back off with the next switch or reboot:

```sh
nh os test -H precision-printing
```

`modules/services/printing.nix` explains the rest. A printer added by URI
(`lpadmin -p NAME -E -v ipp://ADDRESS/ipp/print -m everywhere`) prints without
discovery.

The printing service uses CUPS 2.4.21 (the December 2026 security release) even
while nixpkgs has 2.4.20; this changes its daemon, backends and CLI, not every
application linked to libcups. The release includes the temporary-queue URI
fix (#1751). Its IPP backend still needs the local retry patch: without it a
busy printer can make CUPS report an unprinted job as completed. The VM check
holds a printer busy and verifies retry and eventual delivery. An unreviewed
CUPS version refuses evaluation; nixpkgs 2.4.21 retains just the retry patch.

## AudioBox USB 96 defaults

`desktop` and `precision` select the AudioBox USB 96 as the explicit playback and
recording default when WirePlumber starts with it connected, and whenever its endpoints
reappear after reconnection or a profile change. `modules/services/audiobox-defaults.lua`
updates WirePlumber's normal `default.configured.audio.sink/source` metadata; WirePlumber
remembers each claim as the latest choice and keeps earlier choices as fallback.
No writable state file is replaced by a Nix-store symlink.

You can manually select another device while the AudioBox remains connected: unrelated
rescans do not undo that choice. The next AudioBox reconnection or WirePlumber restart
selects it again. When absent, normal fallback selection still works. Applications that
explicitly target a particular device can keep doing so.

The shared Nix module also gives its output/input session priorities of 1400/2400 for
automatic selection. Both parts match the ALSA card name, not a port-specific path or
transient node ID. Profiles, channels, sample rates, volume, mute, clock-driver priority
and precision's existing Bluetooth policy are unchanged.

The hook is checked against WirePlumber 0.5.19, 0.5.20 and 0.5.21. The only
0.5.21 code change reverts PCI sound-card description renaming; the AudioBox
matches `api.alsa.card.name`, not that description. Default-node hooks and
component dependencies are unchanged. An unreviewed version fails evaluation
until those contracts have been checked and the guard updated.

The policy takes effect after the host's normal reviewed rebuild and a WirePlumber
restart (for example, a reboot). Logging out alone may leave the user service running.
Editing this module neither restarts audio nor changes the current session.

## AirPods in calls on precision

When an app opens the AirPods' mic, WirePlumber switches them from music mode to
headset mode, where one Bluetooth voice link carries both the mic and the call
audio. PipeWire 1.6.9 breaks that mode for the rest of the session: once the
AirPods go back to music mode while audio is still playing into them (you switch
mics mid-call, or an app closes the mic), every later switch to headset mode comes
up with a silent mic and dead call audio. PipeWire 1.6.11 and 1.6.12 have the two
upstream fixes (pipewire!2997 and !3004), which precision used to patch into 1.6.9.
Their bluez5 plugin and device/node parameter caches are identical. Evaluation
fails on any other PipeWire version until someone checks that it has the fixes
and checks bluez-loopback-mute.lua (below) against it.

The AirPods' mic mute is the one the bar's MIC indicator, pavucontrol and F13/F14
show and change. Stock WirePlumber 0.5.18 could hide a mute where none of them
showed it (set just after the AirPods connected, it stayed on once headset mode
started: the bar said LIVE, the call heard nothing) and could undo a mute set
just before a headset switch. `hosts/precision/wireplumber/bluez-loopback-mute.lua`
keeps the mute in the one place those tools use, keeps it across headset
switches, and remembers the last one you set across reconnects (state in
`~/.local/state/wireplumber/bluez-loopback-mute`). While you are muted, a new
headset input is muted before an app can hear it. Gaps that remain: a mute or
unmute sent in the very instant WirePlumber restores the routes at a headset
switch, or one bluez5 rejects during a codec switch, can be lost (the tools then
show what the mic does), and PipeWire (1.6.9, 1.6.11 and 1.6.12 alike) can hand other
programs the previous mute after a change (a cache race the script reads around;
other programs can't). The script logs a warning when
it mutes a headset input that came up live or moves a mute set on the loopback
itself (`journalctl --user -u wireplumber -g bluez-loopback-mute`); its other
corrections, such as keeping your mute over the one WirePlumber stored, show
once you run `wpctl set-log-level "2,s-bluez-loopback-mute:I"`.
The script is checked against WirePlumber 0.5.18 through 0.5.21; 0.5.21 leaves
the route-restore hooks, select-routes data and Bluetooth device creation
unchanged. Evaluation fails on any other version until someone checks it.

WirePlumber keeps its Bluetooth monitor for as long as it runs (its seat
monitoring is off on precision). Since the NVIDIA driver, the kernel switches
the console around every suspend, so the login session goes inactive and back;
seat monitoring would then drop the AirPods and replace the Bluetooth monitor at
each resume. Once, bluez-loopback-mute.lua kept the old monitor, and the AirPods
connected to it but stayed missing from pavucontrol and Meet until WirePlumber
restarted. If they ever go missing like that again:
`systemctl --user restart wireplumber`, then reconnect the AirPods.

If the mic still goes silent mid-call, rebuild the headset nodes: in
pavucontrol's **Configuration** tab, switch the AirPods to another "Headset Head
Unit" codec (CVSD, say), then back to the one you use; WirePlumber remembers the
last one picked. Re-selecting the same entry does nothing.

Firefox has listed two inputs both called "AirPods": one is the mic, the other
records what plays in the AirPods (in testing, the second). Before relying on
one in Meet, keep the call quiet and check that its level bar moves when you
talk.

Precision uses BlueZ 5.88 for its Bluetooth parser memory-safety fixes, with a
temporary source override while nixpkgs has 5.87. Switching leaves the running
Bluetooth daemon unchanged. Before checking the new version, reboot or deliberately
run `sudo systemctl restart bluetooth` (this disconnects Bluetooth devices).
Then re-run the AirPods call checks: mic and playback in Meet, mute/unmute around headset/music
profile switches, reconnect while muted, and suspend/resume followed by another
call. These require the real headset; source comparisons are not a hardware test.

## Voyager firmware build and flash

Oryx remains the editor. Save and compile there, then from the firmware checkout:

```sh
nix run .#voyager-layout-update
nix build .#voyager-firmware --out-link result-voyager
```

Review the fetched revision before flashing. Layer 6 must be entirely
transparent; it activates the custom Swap Hands module. Layer 7 is an alias,
not an Oryx layer: mirror plus navigation pedals request 7, which the hook
expands to navigation 4 plus mirror 6. Mouse 5 is not combined by the pedals.
The accepted layout puts navigation Shift on Tab and GUI/Ctrl/Alt on A/R/S,
keeps mouse 5 unchanged, and uses equals/quote as keyboard mirror holds.

After review, outside a call with all keys/pedals released:

```sh
systemctl --user stop foot-pedal talkd
env NIXPKGS_ALLOW_UNFREE=1 nix run --impure nixpkgs#zapp -- flash result-voyager/*-swap.bin
systemctl --user start foot-pedal talkd
```

Press the physical reset button when Zapp requests bootloader mode; wait for
success before the last command. Use the local custom binary, not an Oryx URL
or `zapp update`, which would install stock firmware. Keep the known-good stock
binary and laptop keyboard available for recovery.

**Flash before activating the alias-7 daemon.** Verify ordinary keys, mirror
holds and F13/F14 first; merge only after the owner's explicit go, then rebuild
and test mirror+nav together. Until that switch, use the matching preview
`voyager-help` package for custom-firmware lookup, not the older installed helper.
Rolling back NixOS does not reflash the keyboard; restoring stock firmware also
requires stopping or rolling back the alias-7 daemon.

Accepted QMK boundaries remain: wait for a layer-tap mirror hold to resolve
(about 200 ms) before typing; keyboard/pedal layer bits are shared; do not hold
a key through a mirror transition and then press its counterpart. For a stuck
modifier, return to unmirrored base, hold its owning mod-tap past the tapping
term, then release it.

## CI

Two jobs, and only one of them gates a merge.

| job | required | needs KVM | what it does |
|---|---|---|---|
| `Host evaluation` | **yes** | no | evaluates `notebook`, `precision` and `precision-printing` toplevels |
| `NixOS VM checks` | no | yes | boots `fingerprint-pam`, `printing-on-demand`, `encrypted-dns`, `secret-service`, `fde-restore`, `fde-encrypt` and `fde-refusals` |

The VM checks run in one step, three at a time; its log ends with each check's
result.

`desktop` is absent from `Host evaluation` because it imports a private
`certus-infra` module, so a public runner cannot evaluate it. That is tracked as
real work, not an oversight; it needs a second deploy key, and an SSH host alias
to offer it, since a deploy key opens one repo. precision imports the private
`nixos-private`, which CI reads with a read-only deploy key: the
`NIXOS_PRIVATE_DEPLOY_KEY` secret.

**A red `NixOS VM checks` is usually not a regression.** GitHub's free runners hand
out `/dev/kvm` unreliably: of the 51 settled runs of this workflow since
2026-08-31, 9 ended red at `Enable and verify KVM` — and every red run in that
window ended there, with every step after it skipped. Check that step first, and
if it failed, `gh run rerun <id> --failed`. It is not a required check precisely
because of this.

What eval-only coverage does **not** catch, so you know what a green badge is worth:
build-time check derivations never run, so a bogus `services.postgresql.settings`
key is green until something builds it; an *aliased* nixpkgs rename only warns; a
freeform systemd key typo like `AlowedCPUs` is silently dropped; and a wrong `name`
or hash in a fixed-output derivation evaluates fine. Realising `system.checks` was
tried to close this and reverted — warm it took 9s, cold it compiled Hyprland for 17
minutes and hit the timeout.

### Disk encryption tooling

`nix build .#rescue-iso` makes an offline installer with a Brazilian keyboard
and instructions in `/root/README`. The following commands default to
precision's original GPT, partition sizes and identifiers (`--help` lists the
overrides). Run them as root from rescue media, with the entire internal
disk idle. Don't run other disk tools alongside them.

- `fde-backup /mnt` saves the GPT, ESP and allocated ext4 blocks on a mounted,
  unlocked LUKS drive, then checks the image, sizes and SHA-256 manifest.
  Use **ext4 with an internal journal** on a single full-length
  `aes-xts-plain64` mapping, with no pending reencryption or key rotation.
  An external journal can expose file data outside encryption. Keep all three
  images and `manifest.json` directly on this filesystem, not behind links or
  mounts from another drive.
  Reconnect, unlock and mount the drive again; run `fde-backup --verify /mnt`.
- `fde-encrypt` shrinks ext4, encrypts in place, checks the temporary copy was
  wiped, grows and checks ext4, and zeroes old swap. Only run it with a verified
  backup and a boot entry prepared for `/dev/mapper/root`. Write down that
  generation number. **Keep the USB stick first in the BIOS boot order for
  the entire conversion**, so any restart, even after a power cut, boots rescue.
  After interruption, rerun `fde-encrypt` there. **Until it succeeds, never boot
  the installed system or run `cryptsetup open` on root, not even read-only.**
  Automatic recovery can bypass the fingerprint check and overwrite good data.
  On a fingerprint mismatch, interrupted final wipe, mixed signatures or dirty
  plaintext, **do not repair or retry**: restore the verified backup.
  Only after `fde-encrypt` reports completion, put the internal disk first
  again or perform boot repair if needed. If boot counting selects an older
  generation after three failed boots, pick the encryption-day generation by
  hand: the older ones cannot open the encrypted root.
  Logs and pre-repair headers in `/run` are private and disappear at reboot.
  Treat these files like the backup.
- `fde-restore --confirm-plaintext /mnt` overwrites the original disk and
  **returns root to plaintext**, losing changes since backup. It requires the
  original disk and partition layout to remain identifiable.

`nix build -L .#checks.x86_64-linux.fde-restore` boots a restored raw partition;
`fde-encrypt` checks encryption, bootloader rescue with `nixos-enter`, and
passphrase boot. `fde-refusals` checks that unsafe layouts, filesystem
errors and failed wipes stop the operation. Two longer checks run locally:
`fde-interruptions` tests Ctrl+C and cuts power during shrink, encryption
(including a short penultimate chunk and the last chunk), final wipe, repair and
filesystem growth; `fde-tpm` tests PCR 7, forgotten-PIN
rescue, recovery key and passphrase fallback, and re-enrolment. Only
disposable test inputs go into these VMs. None changes a host configuration.

**After TPM enrolment:** a wrong PIN prompts again. Repeated guesses can lock
the TPM temporarily; the passphrase still works. Don't guess until lockout.
A firmware or dbx update that changes PCR 7 can cause two PIN prompts before
the passphrase or recovery-key prompt. After a known change, boot with either
independent key, check Secure Boot is still enabled (`bootctl status`), then
re-enrol. Don't re-enrol after an unexplained mismatch.

**Forgotten PIN:** the rescue USB is unsigned. If Secure Boot is on, use the
BIOS password to turn it off temporarily. Boot the USB, become root, check
the partition in `lsblk -o NAME,PARTUUID` and leave it unmounted. Verify the
passphrase or recovery key *before* removing only the TPM slots: the wipe
command alone doesn't check that you know another key.

```sh
dev=/dev/disk/by-partuuid/28407dda-619e-4aa0-9a0b-388725f551b8
cryptsetup open --test-passphrase --disable-external-tokens "$dev" &&
  systemd-cryptenroll "$dev" --wipe-slot=tpm2
```

Remove the USB, restore Secure Boot in the BIOS **before** booting the installed
system, then unlock with the passphrase or recovery key. To re-enrol with a new
PIN after rescue, or replace an outdated PCR policy after a known update:

```sh
sudo systemd-cryptenroll /dev/disk/by-partuuid/28407dda-619e-4aa0-9a0b-388725f551b8 \
  --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 --tpm2-with-pin=yes
```

Test the new PIN on reboot and refresh the encrypted off-disk header backup.

### Checks

```
nix build .#checks.x86_64-linux.fingerprint-pam          # public inputs only
nix build .#checks.x86_64-linux.printing-on-demand       # public inputs only
nix build .#checks.x86_64-linux.secret-service           # public inputs only
nix build .#checks.x86_64-linux.hyprland-session         # public inputs, local only
```

All VM checks need `/dev/kvm`. `fingerprint-pam` takes about a minute
warm; `printing-on-demand` waits out cupsd's idle timeout and takes nearly three.
`fingerprint-pam` proves, against libfprint's virtual reader, that `polkit-1`
accepts a fingerprint on its own and is the only PAM service that consults the
reader. `printing-on-demand` proves, against CUPS's own IPP Everywhere
simulator, that a printer announced over mDNS prints for an ordinary user with no
driver and no queue, that no other host can reach CUPS or wake it, and that cupsd
starts only when something prints and exits by itself afterwards, with the module's
on-demand settings reverted as the control.

`secret-service` proves that an old gnome-keyring file keeps oo7 from starting, that
nothing creates or unlocks the keyring before the first login, and that a prompt can
neither give a new keyring a password nor store one in the clear. It also proves that a
password login on a tty unlocks the keyring with no prompt, and that the keyring file
never holds a stored secret in the clear. Without a login the keyring stays locked; a
failed `passwd` leaves it on the old password, and a successful one moves it to the
new. Its control runs nixpkgs' own oo7 module with
`passwd` hooked in, as nixpkgs master does it. There, after `passwd`, the new password
no longer unlocks the keyring, which is why the module changes the PAM stacks. The
control then runs the recovery above.

`hyprland-session` first logs in on tty2 with tty1 held back and proves it is a
usable shell without a compositor. It then starts real Hyprland sessions on tty1
under Mesa's software renderer. Test-only wrappers hold back both environment
imports so the native target starts before hypridle's environment is ready.
Releasing HM's import must recover hypridle with `WAYLAND_DISPLAY` in its process
environment even while Hyprland's own import remains blocked.
Quitting Hyprland must stop the session and hypridle. CI doesn't run it: the
flake's Hyprland is in no cache CI reads, and building it cold takes most of the
job's 30 minutes.

**Never build a host toplevel in a job that pushes to a cache.** Every host's
closure carries unfree software that may not be redistributed.

## Binary cache

`cuda-maintainers.cachix.org` is intentionally absent from all host configurations.
It served prebuilt CUDA packages, not GPU access; its endpoint now returns HTTP
401. Removing it from NixOS does not remove a separate entry in
`~/.config/nix/nix.conf`, which can override the system cache list. Remove both
its URL and signing key there too. `nix config show` shows the effective settings;
new Nix commands read the corrected user file without a rebuild.

Pull needs nothing: it is armed by the devShell. Push happens from CI on merged
code. If you ever need to push by hand, push only the public CI checks' drivers
(`.driver`, as in `flake.nix`), never the checks themselves, and read `flake.nix`
first.

Do not push a check's OUTPUT by hand. A check's output is its verdict, so once it is
in a trusted signed cache `nix build` substitutes it and the test never runs again
for that closure. That happened once here: a hand-pushed VM-test verdict took the
CI job from 9m20s to 39s with zero subtests executed. The cache has since
been purged, and two belts now prevent a recurrence — CI realises the check with
`--no-substitute`, and `pushFilter` keeps `*-test-run-*` out of the cache — but
there is no `cachix` CLI subcommand for deleting a path, so a mistake here needs the
dashboard to undo.

## desktop

certus-infra's observability stack (Grafana, Tempo, Mimir, Pyroscope) is imported
but off: `certus.observability.enable = false` in desktop's configuration. Its
Tempo config predates Tempo 3, and its Mimir finds no address for its
store-gateway ring.

With it on, one thing will mislead you. `nh os switch` reports "Activation (test)
failed" on every switch, because `tempo.service` fails every activation. The new
system is running anyway, but `nh` stops before registering it and before the
bootloader, so a reboot brings back the previous boot entry. Run `nh os boot` to
make it the boot default, without changing the checkout in between, and only when
both hold:

- the only error in `nh os switch -a --show-activation-logs` is `tempo.service`
  failing;
- `systemctl --user status nixos-activation.service` shows it active since the
  switch, not failed. The switch's own output does not report your user activation.

After any other failure, fix it and switch again instead: `nh os boot` skips
activation, so it would make a broken system the boot default without noticing.

And `bencher` is disabled in `flake.nix` on purpose: its `importCargoLock` fetches a
crate from a legacy crates.io URL that now 403s, which blocks every desktop rebuild.

### Optional local services

Desktop imports the opt-in modules under `modules/services/otel/`,
`modules/services/` and `modules/programs/steam.nix`. Every `local.*.enable`
option defaults to false; importing them changes no running service. For example,
add `local.ollama.enable = true;` to desktop's configuration to select the CUDA
Ollama service, or remove the flag to return to its disabled default.

The flags are `local.otel.{alloy,grafana,loki,tempo,mimir}.enable`,
`local.prometheus.enable` (including its node exporter and scrape job),
`local.postgresql.enable`, `local.ollama.enable`, `local.kanata-ek68.enable`
and `local.steam.enable`. Each flag guards its whole
configuration, including Alloy's config file and systemd adjustments.

Grafana's flag does not enable its Loki, Tempo or Mimir backends: all three must
exist at the configured HTTP endpoints. Without Loki's configured port, its
datasource evaluation fails. Combining the local and private Grafana
provisioning also duplicates datasource entries; changing a listener alone is
not enough.

Before enabling Alloy, free port 4317, which the private observability setup
reserves for another collector. Its destinations must also exist: Loki HTTP
3100, Tempo OTLP 14319 and Mimir HTTP 3300. The private Tempo receiver uses a
different endpoint, so the preserved Alloy configuration does not reach it.

There is one Loki definition: the OTel configuration on HTTP port 3100 replaces
the older commented port-3030 configuration. The Promtail block was dropped,
not extracted: the pinned nixpkgs removed that end-of-life service. Alloy already
provides log forwarding to Loki, but does not reproduce Promtail's journal scrape.

These are the preserved local settings, not overrides for certus-infra's
observability module, should it be turned back on. Grafana and Tempo have
conflicting definitions there; Mimir configures the same existing service; Loki's
gRPC listener conflicts with the private profiler. Reconcile ownership and
listeners before enabling them. An evaluation that succeeds does not prove the
services can start or communicate.

`local.postgresql` is the development database precision runs: localhost only,
`peer` logins on its socket and passwords over TCP. The module's comment says how
to set the role's password.
