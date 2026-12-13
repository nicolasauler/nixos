# The private observability module already owns Grafana, with a different HTTP
# port and datasource list; reconcile those definitions before enabling this.
# This flag does not enable its Loki, Tempo or Mimir backends. Their configured
# HTTP ports must exist and match running services; without Loki's port,
# datasource evaluation fails. Combining this datasource list with the private
# module's also duplicates entries, even after resolving the HTTP-port conflict.
{
  config,
  lib,
  ...
}: let
  cfg = config.local.otel.grafana;
in {
  options.local.otel.grafana.enable = lib.mkEnableOption "the local Grafana dashboard";

  config = lib.mkIf cfg.enable {
    services.grafana = {
      enable = true;
      settings = {
        server = {
          http_addr = "127.0.0.1";
          http_port = 3000;
        };
        security.admin_user = "nic";
        # security.disable_initial_admin_creation = true;
      };
      provision = {
        enable = true;
        datasources.settings.datasources = [
          {
            name = "Loki";
            type = "loki";
            access = "proxy";
            url = "http://127.0.0.1:${toString config.services.loki.configuration.server.http_listen_port}";
          }
          {
            name = "Tempo";
            type = "tempo";
            access = "proxy";
            url = "http://127.0.0.1:${toString config.services.tempo.settings.server.http_listen_port}";
          }
          {
            name = "Mimir";
            type = "prometheus";
            access = "proxy";
            url = "http://127.0.0.1:${toString config.services.mimir.configuration.server.http_listen_port}/prometheus";
          }
        ];
        ## add alerting with sops secrets
        # alerting.contactPoints.settings.contactPoints = [
        #   {
        #     orgId = 1;
        #     name = "Telegram";
        #     receivers = [
        #       {
        #         uid = "1";
        #         type = "telegram";
        #         settings = {
        #         };
        #       }
        #     ];
        #   }
        # ];
      };
    };
  };
}
