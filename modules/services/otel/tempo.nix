# The private observability module already owns Tempo, with different OTLP
# receiver endpoints; reconcile those definitions before enabling this.
{
  config,
  lib,
  ...
}: let
  cfg = config.local.otel.tempo;
in {
  options.local.otel.tempo.enable = lib.mkEnableOption "the local Tempo trace store";

  config = lib.mkIf cfg.enable {
    services.tempo = {
      enable = true;
      settings = {
        server = {
          http_listen_address = "127.0.0.1";
          http_listen_port = 3200;
          grpc_listen_address = "127.0.0.1";
          grpc_listen_port = 9095;
        };
        distributor.receivers = {
          otlp.protocols = {
            http.endpoint = "127.0.0.1:14318";
            grpc.endpoint = "127.0.0.1:14319";
          };
        };
        storage.trace = {
          backend = "local";
          wal.path = "/var/lib/tempo/wal";
          local.path = "/var/lib/tempo/blocks";
        };
        ingester = {
          trace_idle_period = "30s";
          max_block_bytes = 1000000;
          max_block_duration = "5m";
        };
        compactor = {
          compaction = {
            compaction_window = "1h";
            max_block_bytes = 100000000;
            compacted_block_retention = "10m";
          };
        };
      };
    };
  };
}
