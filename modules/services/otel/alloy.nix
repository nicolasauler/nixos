# Before enabling, free port 4317: the private observability setup reserves it
# for another collector. This flag does not start its three backends: Loki on
# HTTP 3100, Tempo on OTLP 14319 and Mimir on HTTP 3300 must be available.
# The private Tempo receiver uses a different endpoint, so it cannot receive
# these traces unchanged.
{
  config,
  lib,
  ...
}: let
  cfg = config.local.otel.alloy;
in {
  options.local.otel.alloy.enable = lib.mkEnableOption "the local Alloy OpenTelemetry collector";

  config = lib.mkIf cfg.enable {
    environment.etc."alloy/client.alloy" = {
      text = ''
        logging {
          level  = "debug"
          format = "logfmt"
        }

        otelcol.receiver.otlp "default" {
          grpc {
            endpoint = "0.0.0.0:4317"
          }

          output {
            logs = [otelcol.processor.batch.default.input]
            traces = [otelcol.processor.batch.default.input]
            metrics = [otelcol.processor.batch.default.input]
          }
        }

        otelcol.processor.batch "default" {
          output {
            logs = [otelcol.exporter.otlphttp.loki.input]
            traces = [otelcol.exporter.otlp.tempo.input]
            metrics = [otelcol.exporter.prometheus.default.input]
          }
        }

        otelcol.exporter.otlphttp "loki" {
          client {
            endpoint = "http://127.0.0.1:3100/otlp"
          }
        }

        otelcol.exporter.otlp "tempo" {
          client {
            endpoint = "http://127.0.0.1:14319"
            tls { insecure = true }
          }
        }

        otelcol.exporter.prometheus "default" {
          forward_to = [prometheus.remote_write.mimir.receiver]
        }

        prometheus.remote_write "mimir" {
          endpoint {
            url = "http://127.0.0.1:3300/api/v1/push"
          }
        }

      '';
    };

    ## in tempo alloy
    #           tls {
    #             insecure = true
    #             insecure_skip_verify = true
    #           }

    services.alloy = {
      enable = true;
    };

    systemd.services.alloy = {
      serviceConfig.TimeoutStopSec = 4;
      reloadTriggers = ["/etc/alloy/client.alloy"];
    };
  };
}
