# Prefer the AudioBox automatically and select it explicitly at session start or
# reconnection. Manual choices remain effective until its next appearance.
{
  config,
  pkgs,
  ...
}: let
  cardName = "AudioBox USB 96";
  wireplumberVersion = config.services.pipewire.wireplumber.package.version;
in {
  services.pipewire.wireplumber.extraScripts."audiobox-defaults.lua" =
    builtins.readFile ./audiobox-defaults.lua;
  services.pipewire.wireplumber.configPackages = [
    (
      if builtins.elem wireplumberVersion ["0.5.19" "0.5.20" "0.5.21"]
      then
        pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/52-audiobox-configured-defaults.conf"
        (builtins.replaceStrings ["@cardName@"] [(builtins.toJSON cardName)]
          (builtins.readFile ./audiobox-defaults.conf))
      else throw "wireplumber ${wireplumberVersion}: review modules/services/audiobox-defaults.lua and audiobox-defaults.conf against its default-node hooks, then update the version guard (checked: 0.5.19, 0.5.20, 0.5.21)"
    )
  ];
  services.pipewire.wireplumber.extraConfig."51-audiobox-defaults" = {
    "monitor.alsa.rules" = [
      {
        matches = [
          {
            # The ALSA card name is stable across USB ports and node IDs.
            "api.alsa.card.name" = cardName;
            "media.class" = "Audio/Sink";
          }
        ];
        actions.update-props."priority.session" = 1400;
      }
      {
        matches = [
          {
            "api.alsa.card.name" = cardName;
            "media.class" = "Audio/Source";
          }
        ];
        actions.update-props."priority.session" = 2400;
      }
    ];
  };
}
