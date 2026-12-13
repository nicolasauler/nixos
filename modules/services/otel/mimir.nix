# The private observability module already owns Mimir. These settings currently
# agree, but configure the same service and storage, not an independent instance.
{
  config,
  lib,
  ...
}: let
  cfg = config.local.otel.mimir;
in {
  options.local.otel.mimir.enable = lib.mkEnableOption "the local Mimir metrics store";

  config = lib.mkIf cfg.enable {
    services.mimir = {
      enable = true;
      configuration = {
        multitenancy_enabled = false;
        server = {
          http_listen_address = "127.0.0.1";
          http_listen_port = 3300;
          grpc_listen_address = "127.0.0.1";
          grpc_listen_port = 9097;
        };

        common = {
          storage = {
            backend = "filesystem";
            filesystem.dir = "/var/lib/mimir/metrics";
          };
        };

        blocks_storage = {
          backend = "filesystem";
          bucket_store.sync_dir = "/var/lib/mimir/tsdb-sync";
          filesystem.dir = "/var/lib/mimir/data/tsdb";
          tsdb.dir = "/var/lib/mimir/tsdb";
        };

        compactor = {
          data_dir = "/var/lib/mimir/data/compactor";
          sharding_ring.kvstore.store = "memberlist";
        };

        limits = {
          compactor_blocks_retention_period = "90d";
        };

        distributor = {
          ring = {
            instance_addr = "127.0.0.1";
            kvstore.store = "memberlist";
          };
        };

        ingester = {
          ring = {
            instance_addr = "127.0.0.1";
            kvstore.store = "memberlist";
            replication_factor = 1;
          };
        };

        ruler_storage = {
          backend = "filesystem";
          filesystem.dir = "/var/lib/mimir/data/rules";
        };

        store_gateway.sharding_ring.replication_factor = 1;
      };
    };
  };
}
