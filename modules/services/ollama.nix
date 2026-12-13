{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.local.ollama;
in {
  options.local.ollama.enable = lib.mkEnableOption "Ollama with CUDA";

  config = lib.mkIf cfg.enable {
    services.ollama = {
      enable = true;
      package = pkgs.ollama-cuda;
    };
  };
}
