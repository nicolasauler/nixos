{...}: {
  imports = [
    ./alloy.nix
    ./grafana.nix
    ./loki.nix
    ./tempo.nix
    ./mimir.nix
  ];
}
