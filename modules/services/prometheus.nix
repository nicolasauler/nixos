{
  config,
  lib,
  ...
}: let
  cfg = config.local.prometheus;
in {
  options.local.prometheus.enable = lib.mkEnableOption "Prometheus with the desktop node exporter";

  config = lib.mkIf cfg.enable {
    services.prometheus = {
      enable = true;
      port = 3020;
      exporters = {
        node = {
          enable = true;
          port = 3021;
          enabledCollectors = ["systemd"];
        };
      };
      scrapeConfigs = [
        {
          job_name = "desktop";
          static_configs = [
            {
              targets = ["127.0.0.1:${toString config.services.prometheus.exporters.node.port}"];
            }
          ];
        }
      ];
    };
  };
}
