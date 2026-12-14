# A development PostgreSQL on port 6543, for this machine only. Nothing listens
# beyond localhost. A Unix-socket login is the OS user of the same name (`peer`:
# `sudo -u postgres psql -p 6543` administers), and a TCP login takes the role's
# password (scram-sha-256), so no local process is a superuser by connecting.
#
# No password lives in this public repo. A new cluster creates the finapp role
# without one; set it with
#   sudo -u postgres psql -p 6543 -c "ALTER ROLE finapp PASSWORD '…'"
# An existing cluster keeps its roles and passwords: initialScript runs only when
# the cluster is created.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.local.postgresql;
in {
  options.local.postgresql.enable = lib.mkEnableOption "a local development PostgreSQL on port 6543";

  config = lib.mkIf cfg.enable {
    services.postgresql = {
      enable = true;
      # The major version is chosen here, not inherited from nixpkgs' default: a
      # new default major would start an empty cluster in a new data directory,
      # and moving the data takes a pg_upgrade. This cluster runs 18.
      package = pkgs.postgresql_18;

      # TCP on localhost only (listen_addresses = localhost).
      enableTCPIP = false;
      settings.port = 6543;

      authentication = lib.mkOverride 10 ''
        #type database DBuser origin-address auth-method
        local all       all                   peer
        host  all       all    127.0.0.1/32   scram-sha-256
        host  all       all    ::1/128        scram-sha-256
      '';

      initialScript = pkgs.writeText "backend-initScript" ''
        CREATE ROLE finapp WITH LOGIN CREATEDB;
        CREATE DATABASE finapp;
        GRANT ALL PRIVILEGES ON DATABASE finapp TO finapp;
      '';
    };
  };
}
