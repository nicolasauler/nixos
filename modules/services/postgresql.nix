# Local connections use trust authentication, so the role never needed a password.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.local.postgresql;
in {
  options.local.postgresql.enable = lib.mkEnableOption "the local PostgreSQL database";

  config = lib.mkIf cfg.enable {
    services.postgresql = {
      enable = true;
      package = pkgs.postgresql;

      enableTCPIP = true;
      settings.port = 6543;

      # ensureDatabases = ["finapp"];
      authentication = pkgs.lib.mkOverride 10 ''
        #type database  DBuser  auth-method
        local all       all     trust

        #type database DBuser origin-address auth-method
        # ipv4
        host  all      all     127.0.0.1/32   trust
        # ipv6
        host all       all     ::1/128        trust
      '';

      initialScript = pkgs.writeText "backend-initScript" ''
        CREATE ROLE finapp WITH LOGIN CREATEDB;
        CREATE DATABASE finapp;
        GRANT ALL PRIVILEGES ON DATABASE finapp TO finapp;
      '';
    };
  };
}
