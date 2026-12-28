# The bar's GPU widget on precision: the Intel Arc's load, and whether the NVIDIA
# card is awake. Desktop's widget polls nvidia-smi, which suits a card that drives
# the displays; here the RTX 2000 Ada sleeps in RTD3 while nothing renders on it, and
# polling would keep waking it. So the load comes from i915's PMU through
# intel_gpu_top (`intelGpuTop`, a CAP_PERFMON wrapper), and the card's state from its
# runtime-PM status in sysfs, which reading never changes.
#
# Lifetime as in desktop's waybar-gpu: the one intel_gpu_top per bar dies with this
# script, a gap of 10 s shows `?` until readings resume, and intel_gpu_top exiting
# shows `?` and ends this successfully, so Waybar restarts it after its
# restart-interval instead of hiding the widget.
{
  pkgs,
  intelGpuTop,
}:
pkgs.writeShellApplication {
  name = "waybar-gpu";
  runtimeInputs = [pkgs.jq];
  text = ''
    # Four columns, like a reading (`%3s%%`), so `?` never shifts the bar.
    unavailable() {
      printf '{"text":"  ?%%","tooltip":"%s","class":"unavailable"}\n' "$1"
    }

    # The NVIDIA display controller, if there is one (class 0x03xxxx; the card's
    # audio function is 0x0403).
    nvidia_status=""
    for device in /sys/bus/pci/devices/*; do
      read -r vendor < "$device/vendor" || continue
      read -r class < "$device/class" || continue
      if [[ $vendor == 0x10de && $class == 0x03* ]]; then
        nvidia_status=$device/power/runtime_status
        break
      fi
    done

    reader_pid=""
    # Armed before the readers start, so no ending of this script outlives them.
    trap '[ -z "$reader_pid" ] || kill "$reader_pid" 2>/dev/null || true' EXIT
    trap 'exit 0' TERM INT HUP
    # Waybar runs this with SIGPIPE ignored; back at its default, jq dies with this
    # script's descriptor and intel_gpu_top with jq, even after a SIGKILL. jq turns
    # each sample of intel_gpu_top's JSON array into one line of Waybar JSON, with
    # @NV…@ left for the card's state.
    # shellcheck disable=SC2016 # $busy is jq's, not the shell's
    exec {readings}< <(exec env --default-signal=PIPE jq -n -c --unbuffered --stream '
      fromstream(1 | truncate_stream(inputs))
      | ([.engines[]?.busy] | max // 0 | round | tostring) as $busy
      | {
          text: (("   " + $busy)[-3:] + "%@NVTEXT@"),
          tooltip: (
            "Intel Arc \(.frequency.actual // 0 | round) MHz, \((.power.GPU // 0) * 10 | round / 10) W\n"
            + (.engines // {} | to_entries | map("\(.key) \(.value.busy | round)%") | join("\n"))
            + "\nNVIDIA @NVSTATE@"
          ),
          class: "@NVCLASS@"
        }
    ' < <(exec env --default-signal=PIPE ${intelGpuTop} -d pci:vendor=8086 -J -s 2000))
    reader_pid=$!

    while true; do
      status=0
      IFS= read -r -t 10 -u "$readings" line || status=$?
      if [ "$status" -gt 128 ]; then
        unavailable "No reading from intel_gpu_top for 10 s"
        continue
      elif [ "$status" -ne 0 ]; then
        unavailable "intel_gpu_top exited"
        exit 0
      fi

      nv_text=""
      nv_class=normal
      if [ -z "$nvidia_status" ]; then
        nv_state="not found"
      elif ! read -r nv_state < "$nvidia_status"; then
        nv_state=unknown
      fi
      case $nv_state in
        suspended) nv_state=asleep ;;
        "not found" | unknown) ;;
        *)
          [ "$nv_state" != active ] || nv_state=awake
          nv_text=" NV"
          nv_class=nvidia-awake
          ;;
      esac
      line=''${line//@NVTEXT@/$nv_text}
      line=''${line//@NVSTATE@/$nv_state}
      printf '%s\n' "''${line//@NVCLASS@/$nv_class}"
    done
  '';
}
