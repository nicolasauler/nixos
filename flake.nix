{
  description = "Nixos config flake";

  # NO `nixConfig` here, deliberately, and the reason is worth keeping because I
  # got it wrong once and shipped the wrong comment.
  #
  # A flake `nixConfig` looks like it scopes a substituter to this repo. It does
  # not. Nix prompts once per (setting, VALUE) pair and then persists the answer
  # user-globally in ~/.local/share/nix/trusted-settings.json — not per flake. So
  # accepting it once arms the cache for every subsequent `nix` command against
  # this flake, including `nixos-rebuild switch --flake .#precision` (whose
  # nixos-system-* closure cache.nixos.org does not carry, so a forged toplevel
  # would be accepted), AND for any OTHER flake that names the same substituter
  # URL. Measured on this machine after a single acceptance: `nix eval` from an
  # unrelated directory printed "Using saved setting for 'extra-substituters =
  # https://nicnixos.cachix.org'". That is exactly the machine-wide trust this
  # repo decided not to grant.
  #
  # It also bought nothing in CI: cachix-action runs `cachix use <name>` itself
  # before any build step, writing the substituter and key into the runner's
  # nix.conf (gated only by `skipAddingSubstituter`, which we leave at false).
  #
  # So the cache is armed in exactly one place: the devShell's own NIX_CONFIG
  # below. On a machine that has never accepted it, a plain `nix build` against
  # this flake correctly gets nothing — verified with a fresh HOME, which printed
  # "ignoring untrusted flake configuration setting 'extra-substituters'".
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # stylix.url = "github:danth/stylix";

    hyprland.url = "github:hyprwm/Hyprland";

    nixvim = {
      url = "github:nix-community/nixvim";
      # If using a stable channel you can use `url = "github:nix-community/nixvim/nixos-<version>"`
      # no nixpkgs follows: nixvim recommends building against its own tested nixpkgs pin
    };

    # Ladybird 2026.51.2 from NixOS/nixpkgs#584562, the build tested on precision: GPU
    # painting and WebGL work under its sandbox there, unlike the snapshot in
    # nixos-unstable. No follows, so it stays that exact build. Drop it once
    # nixos-unstable ships 2026.51.2 or later.
    nixpkgs-ladybird.url = "github:NixOS/nixpkgs/d86b8672c45acbac5313adb2173d79a30583d7d3";

    # Host config kept out of this public repo, for precision and desktop. Private
    # like certus-infra; CI reads it with a read-only deploy key (see ci.yaml).
    nixos-private.url = "git+ssh://git@github.com/nicolasauler/nixos-private.git";

    certus-infra = {
      url = "git+ssh://git@github.com/nicolasauler/certus_infra.git";
      inputs.nixpkgs.follows = "nixpkgs";
      # Only the observability module is used. Keep unused inputs out of this
      # public lock: an empty follows points them at this flake itself.
      inputs.buildbot-nix.follows = "";
      inputs.bencher.follows = "";
    };
    # certus-infra.url = "git+file:///home/nic/certus/certus_infra.git/main";
  };

  outputs = {
    self,
    nixpkgs,
    ...
  } @ inputs: let
    system = "x86_64-linux";
    tools = import ./fde {inherit pkgs;};
    pkgs = import nixpkgs {
      inherit system;
      config = {
        allowUnfree = true;
        # cudaSupport = true;
      };
    };
  in {
    # Replaces the old shell.nix, which did `import <nixpkgs> {}` — the channel,
    # so it was unpinned and impure and had nothing to do with the nixpkgs these
    # hosts are actually built from. This shell uses the locked input.
    #
    # It is also the right scope for the cache, but via the `NIX_CONFIG` attribute
    # below and NOT via a flake `nixConfig` — see the top of this file for why that
    # would not have scoped anything. Consequence worth knowing: `nix print-dev-env`
    # exports NIX_CONFIG and nix-direnv sources it, so every process started from
    # this directory inherits the cache, including `nixos-rebuild switch --flake
    # .#precision`, whose nixos-system-* closure cache.nixos.org cannot contradict.
    # That is a much narrower scope than user-global-and-permanent, but the most
    # security-relevant consumer is still inside it. To switch without the cache:
    # `NIX_CONFIG= nixos-rebuild switch --flake .#precision`, or run it from
    # outside the checkout.
    devShells.${system}.default = pkgs.mkShell {
      packages = with pkgs; [
        alejandra # formatter this repo is written with
        python3 # the VM tests' testScript is Python
        # Pushing to nicnixos. READ THE WARNING BELOW BEFORE YOU DO.
        cachix
        actionlint # .github/workflows/ci.yaml is a required-check surface
      ];

      # This — not a machine-wide substituter — is what makes the cache live
      # locally. It applies to `nix` commands run inside this shell, which direnv
      # enters on cd (`nix print-dev-env` exports NIX_CONFIG, so nix-direnv picks
      # it up), and to nothing else: nicnixos only ever holds what this repo
      # builds, so putting it in `nix.settings` would add a pointless lookup to
      # every unrelated `nix build` on the machine.
      #
      # NEVER put a secret in this attribute. It is a full nix config surface —
      # `access-tokens`, `netrc-file`, `post-build-hook` all live here — and
      # mkShell env attrs land VERBATIM in the devShell's derivation, which is
      # world-readable in the store (mode 444) and gets pushed to the PUBLIC cache
      # like any other built path. A URL and a public key are fine. An
      # `access-tokens = github.com=…` for the private inputs would be published.
      # Note also that these are assignments, not appends: entering this
      # shell REPLACES an inherited NIX_CONFIG rather than extending it.
      #
      # Only the substituter: the cache's signing key is trusted by precision's
      # and desktop's own nix.settings, which also list it as a trusted
      # substituter. nic is not a Nix trusted user there, so the daemon ignores a
      # key a client supplies and warns about it on every `nix` command run here.
      NIX_CONFIG = ''
        extra-substituters = https://nicnixos.cachix.org
      '';

      # PUSHING, and the warning belongs HERE rather than only in ci.yaml, because
      # this is the path a human actually takes and ci.yaml is not what they are
      # reading when they take it.
      #
      #   cachix watch-exec nicnixos -- nix build .#checks.x86_64-linux.fingerprint-pam.driver
      #
      # The rule is about the CLOSURE, not the subcommand. `watch-exec` pushes what
      # that one command realises; `cachix push nicnixos <path>` pushes what you
      # name; and `cachix watch-store nicnixos` takes no installable at all and
      # pushes everything the machine builds while it runs — so starting it and then
      # running any `nixos-rebuild` publishes that host's closure. Never use
      # `watch-store` against this cache on a machine that builds hosts, which is
      # all of them.
      #
      # What must never reach a PUBLIC cache: any
      # `nixosConfigurations.*.config.system.build.toplevel`. Every host's closure
      # carries unfree software that may not be redistributed, and one push
      # publishes it permanently.
      #
      # The drivers of `checks.fingerprint-pam`, `checks.printing-on-demand`,
      # `checks.encrypted-dns`, `checks.secret-service` (a throwaway test user
      # password), and `checks.fde-restore`, `checks.fde-encrypt` and
      # `checks.fde-refusals` (disposable test passphrases) are safe to push, but note WHY: safe by
      # VALUE, not by structure — none declares a credential. Add a real one to
      # any and every push of that driver publishes it to a PUBLIC cache,
      # permanently, with no other signal. Push `.driver`, never the check
      # itself: a check's output is its verdict (README, "Binary cache").
    };

    # Adding a check here? Know this before you also wire it into CI or push it to
    # the cache: `fingerprint-pam`, `printing-on-demand` and `encrypted-dns` are
    # public and safe by VALUE, not by structure. The fingerprint node's only user
    # has no password, and neither do the printing nodes', whose printer takes
    # jobs unauthenticated; the DNS node has no users or secrets at all; the
    # secret-service nodes' passwords and secret are throwaway fixtures.
    # Keep them that way. The pushing side of this is enforced in
    # .github/workflows/ci.yaml and explained next to the devShell's push
    # instructions above.
    checks.${system} = {
      inherit (import ./tests/fde.nix {inherit pkgs tools;}) fde-restore fde-encrypt fde-interruptions fde-refusals fde-tpm;
      # Takes only `pkgs`: it imports ./modules/services/fingerprint.nix directly
      # and drives libfprint's virtual reader, so it needs no flake input.
      fingerprint-pam = import ./tests/fingerprint-pam.nix {
        inherit pkgs;
      };
      # Same shape: imports ./modules/services/printing.nix, and its printer is
      # CUPS's own IPP Everywhere simulator on a second node.
      printing-on-demand = import ./tests/printing-on-demand.nix {
        inherit pkgs;
      };
      # Same shape: imports ./modules/system/encrypted-dns.nix, and its
      # containers run a busybox image built here, so no registry is needed.
      encrypted-dns = import ./tests/encrypted-dns.nix {
        inherit pkgs;
      };
      # Same shape: imports ./modules/system/secret-service.nix.
      secret-service = import ./tests/secret-service.nix {
        inherit pkgs;
      };
      # Imports ./modules/programs/hyprland/session.nix with Home Manager and the
      # flake's Hyprland, both public inputs. Its user has no password either.
      # Not in CI: no cache CI reads has the flake's Hyprland (README, "Checks").
      hyprland-session = import ./tests/hyprland-session.nix {
        inherit pkgs;
        inherit (inputs) home-manager hyprland;
      };
    };

    # The Voyager's firmware, built here rather than in Oryx so it can carry a QMK
    # module (Swap Hands on the mirror layer): see firmware/voyager/default.nix.
    packages.${system} = {
      inherit (tools) fde-backup fde-restore fde-encrypt;
      rescue-iso = import ./fde/iso.nix {inherit nixpkgs system tools;};
      voyager-firmware = pkgs.callPackage ./firmware/voyager {};
      voyager-layout-update = pkgs.callPackage ./firmware/voyager/update {};
    };

    nixosConfigurations = {
      notebook = nixpkgs.lib.nixosSystem {
        inherit pkgs;
        specialArgs = {inherit inputs;};
        modules = [
          ./hosts/notebook/configuration.nix
        ];
      };
      desktop = nixpkgs.lib.nixosSystem {
        inherit pkgs;
        specialArgs = {inherit inputs;};
        modules = [
          # inputs.stylix.nixosModules.stylix
          inputs.certus-infra.nixosModules.observability
          # bencher: disabled until certus-infra bumps it — its importCargoLock
          # fetches async-stripe-1.0.0-rc.3 from the legacy crates.io download
          # URL, which now returns 403 and blocks every desktop rebuild.
          # inputs.certus-infra.nixosModules.bencher
          ./hosts/desktop/configuration.nix
        ];
      };
      precision = nixpkgs.lib.nixosSystem {
        inherit pkgs;
        specialArgs = {inherit inputs;};
        modules = [
          ./hosts/precision/configuration.nix
        ];
      };
      # precision with printer discovery on (modules/services/printing.nix), for the
      # session that needs it: `nh os test -H precision-printing`. `test` leaves
      # the boot entry alone, so the next switch or reboot turns discovery off again.
      precision-printing = self.nixosConfigurations.precision.extendModules {
        modules = [{local.printing.discovery.enable = true;}];
      };
    };
  };
}
