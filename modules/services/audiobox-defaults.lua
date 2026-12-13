-- Set the user's configured defaults when an AudioBox endpoint first becomes
-- available in this session, including after reconnection/profile recreation.
-- A later manual choice is left alone until a new AudioBox node appears.
local args = (...):parse ()
local seen = {}
local log = Log.open_topic ("s-audiobox-defaults")

SimpleEventHook {
  name = "default-nodes/configure-audiobox",
  before = { "default-nodes/find-selected-default-node" },
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "select-default-node" },
      Constraint { "default-node.type", "c", "audio.sink", "audio.source" },
    },
  },
  execute = function (event)
    local kind = event:get_properties () ["default-node.type"]
    local media_class = kind == "audio.sink" and "Audio/Sink" or "Audio/Source"
    local available = event:get_data ("available-nodes")
    if not available then
      return
    end
    local target

    for _, props in ipairs (available:parse ()) do
      if props ["api.alsa.card.name"] == args.card_name and
          props ["media.class"] == media_class then
        target = props
        break
      end
    end

    -- A route/port can disappear from a scan without the node reconnecting.
    if not target then
      return
    end
    local serial = target ["object.serial"]
    if seen [kind] == serial then
      return
    end

    local om = event:get_source ():call ("get-object-manager", "metadata")
    local metadata = om:lookup { Constraint { "metadata.name", "=", "default" } }
    if not metadata then
      return
    end

    local name = target ["node.name"]
    seen [kind] = serial
    metadata:set (0, "default.configured." .. kind, "Spa:String:JSON",
        Json.Object { name = name }:to_string ())
    log:info ("configured " .. kind .. " to " .. name)
  end,
}:register ()
