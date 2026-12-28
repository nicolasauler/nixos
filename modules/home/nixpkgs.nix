# home-manager instantiates its own nixpkgs (useGlobalPkgs is not set), so the
# allowUnfree in flake.nix covers system packages but not anything home-manager
# installs.
{lib, ...}: {
  # Allow-list rather than a blanket allowUnfree, so a new unfree dependency has to be
  # added here deliberately instead of slipping in. cpptools is needed for the cppdbg
  # adapter that drives rr — see modules/programs/nixvim/plugins/debug.nix.
  nixpkgs.config.allowUnfreePredicate = pkg:
    builtins.elem (lib.getName pkg) [
      "vscode-extension-ms-vscode-cpptools"
    ];

  nixpkgs.overlays = [
    # pyotp 2.12 rejects the short OTP secret in pykeepass 4.2.0's test databases, so
    # its tests fail, and with them qutebrowser, which carries pykeepass for its
    # KeePass userscript. This applies nixpkgs' own fix (NixOS/nixpkgs#607720, merged
    # 2026-12-26) until nixos-unstable has it; it steps aside once the package
    # already lists that patch, so the channel catching up can't break the build.
    (_: prev: {
      pythonPackagesExtensions =
        prev.pythonPackagesExtensions
        ++ [
          (_: pyprev: {
            pykeepass = pyprev.pykeepass.overridePythonAttrs (old:
              lib.optionalAttrs
              (!lib.any (p: lib.hasSuffix "fix-tests-with-pyotp-2.12.patch" (toString p)) (old.patches or []))
              {
                patches =
                  (old.patches or [])
                  ++ [
                    (prev.fetchpatch {
                      url = "https://raw.githubusercontent.com/NixOS/nixpkgs/7eb103771ed566f3812a782eeb6de97e84bacb09/pkgs/development/python-modules/pykeepass/fix-tests-with-pyotp-2.12.patch";
                      hash = "sha256-Ifaqe59+bwiv+4Ua8j+Kd0haCMQSeqgFZY+wj6Zxl70=";
                    })
                  ];
              });
          })
        ];
    })
  ];
}
