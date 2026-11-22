{ config, pkgs, lib, nixpkgs-unstable, ... }:

let
  unstablePkgs = import nixpkgs-unstable {
    system = pkgs.system;
    config.allowUnfree = true;
  };

  # Dashboard Node Exporter Full (grafana.com #1860, rev 37)
  # Téléchargé au build, provisionné automatiquement par Grafana
  grafanaDashboards = pkgs.runCommand "grafana-dashboards" {} ''
    mkdir -p $out
    cp ${pkgs.fetchurl {
      url = "https://grafana.com/api/dashboards/1860/revisions/37/download";
      hash = "sha256-1DE1aaanRHHeCOMWDGdOS1wBXxOF84UXAjJzT5Ek6mM=";
      name = "node-exporter-full.json";
    }} $out/node-exporter-full.json
    # Patch le dashboard pour utiliser notre datasource "VictoriaMetrics"
    ${pkgs.gnused}/bin/sed \
      -e 's/\''${DS__VICTORIAMETRICS}/VictoriaMetrics/g' \
      -e 's/"uid": "xfpJB9FGz"/"uid": "victoriametrics"/g' \
      ${pkgs.fetchurl {
        url = "https://grafana.com/api/dashboards/11074/revisions/9/download";
        hash = "sha256-iT9AKe6bPgeX662YndR7jfUW7U0Hjyje0tbY33u9EGU=";
        name = "node-exporter-overview.json";
      }} > $out/node-exporter-overview.json

    # Dashboard custom provisionné (déclaratif) pour poppy
    cp ${./services/monitoring/dashboards/poppy-storage.json} $out/poppy-storage.json
  '';

  # Scrape policy owned by Myosotis. Host identity and placement remain canonical
  # in hosts/*/inventory.yaml; this list only controls monitoring enrollment.
  monitoredHosts = import ./monitoring-targets.nix;
  remoteScrapeTargets = lib.concatMapStrings (host:
    "      - targets: [\"${host}:9100\"]\n        labels:\n          host: \"${host}\"\n"
  ) monitoredHosts;

  # Limite l'alerte d'indisponibilité aux hosts encore déclarés comme monitorés.
  # Sans ce filtre, une ancienne série `up=0` peut continuer à ressortir pendant le
  # lookback VictoriaMetrics après le retrait d'une target.
  monitoredHostsRegex = lib.concatStringsSep "|" ([ "myosotis" ] ++ monitoredHosts);

  backupWeeklyReport = pkgs.writeShellApplication {
    name = "backup-weekly-report";
    runtimeInputs = with pkgs; [ coreutils curl gawk jq gnused ];
    text = builtins.readFile ./scripts/backup-weekly-report.sh;
  };
in
{
  imports = [
    ./hardware-configuration.nix
    (import ../../nix/modules/home-manager/sops.nix { defaultSopsFile = ../../hosts/myosotis/secrets/myosotis.yaml; })
    ../../nix/modules/home-manager/tailscale.nix
    ../../nix/modules/home-manager/tailscale-dns.nix
    ../../nix/modules/monitoring/node-exporter.nix
    ../../nix/modules/monitoring/promtail.nix
  ];

  system.stateVersion = "25.05";

  # Réseau
  networking.hostName = "myosotis";  # VM Observabilité - Monitoring centralisé
  networking.useDHCP = true;

  # Configuration de base héritée des modules communs
  # Les modules importés ci-dessus fournissent :
  # - Utilisateur jeremie avec sudo
  # - SSH avec clés publiques
  # - Tailscale pour réseau privé
  # - Sops pour gestion des secrets
  services.tailscale.package = unstablePkgs.tailscale;

  # Secrets spécifiques à myosotis
  sops.secrets.grafana_admin_password = {
    owner = "grafana";
  };
  sops.secrets."gmail/from" = {
    owner = "grafana";
  };
  sops.secrets."gmail/app_password" = {
    owner = "grafana";
  };
  sops.secrets."gmail/to" = {
    owner = "grafana";
  };
  sops.secrets."slack/webhook_url" = {
    owner = "grafana";
  };
  sops.secrets."telegram/bot_token" = {
    owner = "grafana";
  };
  sops.secrets."telegram/chat_id" = {
    owner = "grafana";
  };

  # ==========================================================================
  # VictoriaMetrics - TSDB métriques (compatible Prometheus)
  # ==========================================================================

  # Fichier de config scrape (format Prometheus)
  # Définit les cibles que VictoriaMetrics va interroger toutes les 15s
  # Scrape config generated from the Myosotis-owned monitoring policy.
  # myosotis scrape localhost, les autres via hostname MagicDNS
  environment.etc."victoriametrics/scrape.yml".text = ''
    scrape_configs:
      - job_name: "node"
        scrape_interval: 15s
        static_configs:
          - targets: ["localhost:9100"]
            labels:
              host: "myosotis"
    ${remoteScrapeTargets}
      - job_name: "caddy"
        scrape_interval: 15s
        static_configs:
          - targets: ["hawthorn:9180"]
            labels:
              host: "hawthorn"
      - job_name: "gitea"
        scrape_interval: 15s
        static_configs:
          - targets: ["dandelion:3000"]
            labels:
              host: "dandelion"
        metrics_path: "/metrics"
      - job_name: "postgres"
        scrape_interval: 15s
        static_configs:
          - targets: ["dandelion:9187"]
            labels:
              host: "dandelion"
  '';

  services.victoriametrics = {
    enable = true;
    listenAddress = ":8428";
    extraOptions = [
      "-retentionPeriod=12"
      "-promscrape.config=/etc/victoriametrics/scrape.yml"
    ];
  };

  # ==========================================================================
  # Loki - Stockage et indexation des logs
  # ==========================================================================
  services.loki = {
    enable = true;
    configuration = {
      auth_enabled = false;
      server.http_listen_port = 3100;

      ingester = {
        lifecycler = {
          address = "127.0.0.1";
          ring = {
            kvstore.store = "inmemory";
            replication_factor = 1;
          };
        };
        chunk_idle_period = "1h";
        max_chunk_age = "1h";
        chunk_retain_period = "30s";
      };

      schema_config.configs = [{
        from = "2025-01-01";
        store = "tsdb";
        object_store = "filesystem";
        schema = "v13";
        index = {
          prefix = "index_";
          period = "24h";
        };
      }];

      storage_config.filesystem.directory = "/var/lib/loki/chunks";
      storage_config.tsdb_shipper = {
        active_index_directory = "/var/lib/loki/tsdb-active";
        cache_location = "/var/lib/loki/tsdb-cache";
      };

      limits_config = {
        reject_old_samples = true;
        reject_old_samples_max_age = "168h";  # 7 jours max d'ancienneté à l'ingestion
      };

      compactor = {
        working_directory = "/var/lib/loki/compactor";
        retention_enabled = true;
        delete_request_store = "filesystem";
      };

      # Rétention 30 jours
      limits_config.retention_period = "720h";
    };
  };

  # ==========================================================================
  # Grafana - Interface web de visualisation
  # ==========================================================================
  services.grafana = {
    enable = true;
    settings = {
      server = {
        http_addr = "127.0.0.1";
        http_port = 3000;
        root_url = "https://host.tailnet.example";
      };
      security = {
        admin_user = "admin";
        admin_password = "$__file{/run/secrets/grafana_admin_password}";
      };
      analytics = {
        reporting_enabled = false;
        check_for_updates = false;
      };

      # SMTP Gmail pour les alertes email
      smtp = {
        enabled = true;
        host = "smtp.gmail.com:587";
        user = "$__file{/run/secrets/gmail/from}";
        password = "$__file{/run/secrets/gmail/app_password}";
        from_address = "$__file{/run/secrets/gmail/from}";
        from_name = "Grafana Myosotis";
      };
    };

    # Datasources préconfigurées (provisioning)
    provision.datasources.settings.datasources = [
      {
        name = "VictoriaMetrics";
        uid = "victoriametrics";
        type = "prometheus";
        url = "http://localhost:8428";
        isDefault = true;
        access = "proxy";
      }
      {
        name = "Loki";
        uid = "loki";
        type = "loki";
        url = "http://localhost:3100";
        access = "proxy";
      }
    ];

    # Dashboards provisionnés (chargés automatiquement au démarrage)
    provision.dashboards.settings.providers = [{
      name = "default";
      options.path = grafanaDashboards;
    }];

    # Modèle réservé au contact Telegram : ne pas remplacer le modèle Grafana global.
    provision.alerting.templates.settings = {
      apiVersion = 1;
      templates = [{
        orgId = 1;
        name = "infra-telegram";
        template = builtins.readFile ./services/monitoring/telegram-alerts.tmpl;
      }];
    };

    # Contact points pour les alertes
    provision.alerting.contactPoints.settings = {
      contactPoints = [
        {
          name = "email";
          receivers = [{
            uid = "email";
            type = "email";
            settings.addresses = "$__file{/run/secrets/gmail/to}";
          }];
        }
        {
          name = "slack";
          receivers = [{
            uid = "slack";
            type = "slack";
            settings = {
              url = "$__file{/run/secrets/slack/webhook_url}";
              title = ''{{ template "default.title" . }}'';
              text = ''{{ template "default.message" . }}'';
            };
          }];
        }
        {
          name = "telegram";
          receivers = [{
            uid = "telegram";
            type = "telegram";
            settings = {
              bottoken = "$__file{/run/secrets/telegram/bot_token}";
              # Grafana 11 valide `chatid` comme string avant envoi. Le provider
              # `$__file{}` injecte le contenu brut du fichier et transforme un
              # chat_id numérique en number YAML, donc on garde l'identifiant
              # non sensible directement en string dans le provisioning.
              chatid = "1424968037";
              parse_mode = "HTML";
              disable_web_page_preview = true;
              message = ''{{ template "infra.telegram.message" . }}'';
            };
          }];
        }
      ];
    };

    # Politique de notification : critical → email + telegram (+ slack fallback), le reste → slack
    provision.alerting.policies.settings = {
      policies = [
        {
          receiver = "slack";
          group_by = [ "alertname" "host" ];
          group_wait = "30s";
          group_interval = "5m";
          repeat_interval = "24h";
          routes = [
            {
              receiver = "email";
              matchers = [ "severity=critical" ];
              continue = true;
            }
            {
              receiver = "telegram";
              matchers = [ "severity=critical" ];
              continue = true;
            }
          ];
        }
      ];
    };

    # ==========================================================================
    # Règles d'alerte provisionnées
    # ==========================================================================
    provision.alerting.rules.settings = {
      apiVersion = 1;
      groups = [{
        orgId = 1;
        name = "Infrastructure";
        folder = "Infrastructure";
        interval = "1m";
        rules = [
          # 1. Disque > 80% (critical → email + telegram)
          # dandelion est exclu de cette règle générique: son backup Gitea quotidien
          # à 02:00 crée un pic temporaire attendu sur /. Une règle dédiée ci-dessous
          # alerte uniquement si ce pic devient durable.
          {
            uid = "disk-usage-high";
            title = "Disk usage > 80%";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''100 - (node_filesystem_avail_bytes{mountpoint="/",fstype!~"tmpfs|overlay",host!="dandelion"} / node_filesystem_size_bytes{mountpoint="/",fstype!~"tmpfs|overlay",host!="dandelion"}) * 100'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 80 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "5m";
            labels = { severity = "critical"; };
            annotations = {
              summary = "Disque > 80% sur {{ $labels.host }}";
              description = "Usage actuel : {{ $values.B }}%";
            };
          }
          # 1b. Disque Dandelion durablement haut (critical → email + telegram)
          {
            uid = "disk-usage-high-dandelion-sustained";
            title = "Disk usage > 80% dandelion sustained";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 3600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''100 - (node_filesystem_avail_bytes{mountpoint="/",fstype!~"tmpfs|overlay",host="dandelion"} / node_filesystem_size_bytes{mountpoint="/",fstype!~"tmpfs|overlay",host="dandelion"}) * 100'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 3600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 3600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 80 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "30m";
            labels = { severity = "critical"; };
            annotations = {
              summary = "Disque Dandelion > 80% durablement";
              description = "Usage actuel : {{ $values.B }}%. Le backup Gitea peut créer un pic court vers 02:00; cette alerte signale un niveau élevé qui dure au-delà du pic nominal.";
            };
          }
          # 2. RAM > 90% (warning → slack)
          {
            uid = "ram-usage-high";
            title = "RAM usage > 90%";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 90 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "5m";
            labels = { severity = "warning"; };
            annotations = {
              summary = "RAM > 90% sur {{ $labels.host }}";
              description = "Usage actuel : {{ $values.B }}%";
            };
          }
          # 3. CPU > 90% pendant 5min (warning → slack)
          {
            uid = "cpu-usage-high";
            title = "CPU usage > 90%";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''100 - (avg by(host) (rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100)'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 90 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "5m";
            labels = { severity = "warning"; };
            annotations = {
              summary = "CPU > 90% sur {{ $labels.host }}";
              description = "Usage actuel : {{ $values.B }}%";
            };
          }
          # 4. Host injoignable depuis 2min (critical → email + telegram)
          {
            uid = "host-unreachable";
            title = "Host unreachable";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''up{job="node",host=~"${monitoredHostsRegex}"}'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "lt"; params = [ 1 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "Alerting";
            execErrState = "Alerting";
            for = "5m";
            labels = { severity = "critical"; };
            annotations = {
              summary = "Host {{ $labels.host }} injoignable";
              description = "Aucune métrique reçue depuis 5 minutes";
            };
          }
          # 5. Reboot détecté - uptime < 5min (info → slack)
          {
            uid = "host-reboot";
            title = "Host reboot detected";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = "node_time_seconds - node_boot_time_seconds";
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "lt"; params = [ 300 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "0s";
            labels = { severity = "info"; };
            annotations = {
              summary = "Reboot détecté sur {{ $labels.host }}";
              description = "Uptime : {{ $values.B }} secondes";
            };
          }
          # 5a. Backup Gitea Dandelion échoué (P0 immédiat → email + telegram)
          {
            uid = "dandelion-gitea-backup-failed-p0";
            title = "P0 Dandelion Gitea backup failed";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(
                    node_systemd_unit_state{host="dandelion",name="gitea-restic-backup.service",state="failed"} == 1
                    or gitea_restic_backup_last_run_success{host="dandelion"} == 0
                  )'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "threshold"; expression = "B"; conditions = [{ evaluator = { type = "gt"; params = [ 0.5 ]; }; }]; refId = "C"; };
              }
            ];
            noDataState = "OK";
            execErrState = "Alerting";
            for = "0s";
            labels = { severity = "critical"; priority = "p0"; area = "backup"; host = "dandelion"; };
            annotations = {
              summary = "P0 — la sauvegarde Gitea de Dandelion a échoué";
              description = "Intervention immédiate requise : vérifier gitea-restic-backup.service et la fraîcheur du dernier snapshot cohérent.";
            };
          }
          # 5b. Dernier snapshot Gitea Dandelion trop ancien ou métrique absente (P0)
          {
            uid = "dandelion-gitea-backup-stale-p0";
            title = "P0 Dandelion Gitea backup stale";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(
                    time() - gitea_restic_backup_last_success_timestamp_seconds{host="dandelion"}
                  ) or (
                    (up{job="node",host="dandelion"} == 1) * 999999
                    unless on(host) gitea_restic_backup_last_success_timestamp_seconds{host="dandelion"}
                  )'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "threshold"; expression = "B"; conditions = [{ evaluator = { type = "gt"; params = [ 93600 ]; }; }]; refId = "C"; };
              }
            ];
            noDataState = "OK";
            execErrState = "Alerting";
            for = "5m";
            labels = { severity = "critical"; priority = "p0"; area = "backup"; host = "dandelion"; };
            annotations = {
              summary = "P0 — aucun snapshot Gitea Dandelion récent";
              description = "Le dernier snapshot cohérent date de plus de 26 heures, ou sa métrique de fraîcheur a disparu alors que Dandelion est joignable.";
            };
          }
          # 6. Service backup/prune en failed (critical → email + telegram)
          {
            uid = "backup-service-failed";
            title = "Backup or prune service failed";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''node_systemd_unit_state{host=~"dandelion|mimosa",name=~"(gitea-restic|j12zdotcom-surrealdb-restic)-(backup|prune|check)[.]service",state="failed"}'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 0.5 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "1m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Service backup/prune failed sur {{ $labels.host }}";
              description = "Unité en échec : {{ $labels.name }}";
            };
          }
          # 7. Timer backup/prune inactif (critical → email + telegram)
          {
            uid = "backup-timer-inactive";
            title = "Backup or prune timer inactive";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''1 - node_systemd_unit_state{host=~"dandelion|mimosa",name=~"(gitea-restic|j12zdotcom-surrealdb-restic)-(backup|prune|check)[.]timer",state="active"}'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 0.5 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "5m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Timer backup/prune inactif sur {{ $labels.host }}";
              description = "Timer inactif : {{ $labels.name }}";
            };
          }
          # 8. Backup/prune quotidien trop ancien (critical → email + telegram)
          {
            uid = "backup-timer-stale";
            title = "Backup or prune timer stale";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(
                    time() - node_systemd_timer_last_trigger_seconds{host=~"dandelion|mimosa",name=~"gitea-restic-backup[.]timer|j12zdotcom-surrealdb-restic-backup[.]timer"}
                  ) and node_systemd_timer_last_trigger_seconds{host=~"dandelion|mimosa",name=~"gitea-restic-backup[.]timer|j12zdotcom-surrealdb-restic-backup[.]timer"} > 0'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 129600 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "10m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Backup/prune trop ancien sur {{ $labels.host }}";
              description = "Timer {{ $labels.name }} non déclenché depuis {{ $values.B }} secondes (> 36h).";
            };
          }

          # 9. Timer backup attendu absent des métriques (critical → email + telegram)
          {
            uid = "backup-timer-missing";
            title = "Expected backup timer missing from metrics";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(
                    absent(node_systemd_unit_state{host="dandelion",name="gitea-restic-backup.timer",state="active"})
                    or absent(node_systemd_unit_state{host="dandelion",name="gitea-restic-prune.timer",state="active"})
                    or absent(node_systemd_unit_state{host="dandelion",name="gitea-restic-check.timer",state="active"})
                    or absent(node_systemd_unit_state{host="mimosa",name="j12zdotcom-surrealdb-restic-backup.timer",state="active"})
                    or absent(node_systemd_unit_state{host="mimosa",name="j12zdotcom-surrealdb-restic-prune.timer",state="active"})
                    or absent(node_systemd_unit_state{host="mimosa",name="j12zdotcom-surrealdb-restic-check.timer",state="active"})
                  ) and on(host) up{job="node",host=~"dandelion|mimosa"} == 1'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 0.5 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "15m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Timer backup attendu absent des métriques sur {{ $labels.host }}";
              description = "Le timer attendu {{ $labels.name }} n'est plus exposé par Node Exporter alors que le host est joignable.";
            };
          }
          # 9a.0a. Workload backup Daisy non conforme (critical → email + telegram)
          {
            uid = "daisy-backup-noncompliant";
            title = "Daisy workload backup noncompliant";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(
                    daisy_backup_service_failed{host="daisy"} == 1
                    or (daisy_backup_timer_active{host="daisy"} == 0 and daisy_backup_expected_active{host="daisy"} == 1)
                    or (daisy_backup_check_success{host="daisy"} == 0 and daisy_backup_paused{host="daisy"} == 0)
                  ) and on(app,ct_host,ctid,expected_state,service,timer) (daisy_backup_shared_contract{host="daisy"} == 1)'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "threshold"; expression = "B"; conditions = [{ evaluator = { type = "gt"; params = [ 0.5 ]; }; }]; refId = "C"; };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "10m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Backup Daisy non conforme : {{ $labels.app }} ({{ $labels.ct_host }})";
              description = "Le timer/service est en échec, inactif ou invisible pour le collecteur Daisy.";
            };
          }
          # 9a.0b. Collecteur backup Daisy muet (critical → email + telegram)
          {
            uid = "daisy-backup-collector-stale";
            title = "Daisy backup collector stale";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 7200; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(time() - daisy_backup_status_collector_last_run_seconds{host="daisy"}) or ((up{job="node",host="daisy"} == 1) * 999999 unless on(host) daisy_backup_status_collector_last_run_seconds{host="daisy"})'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 7200; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 7200; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "threshold"; expression = "B"; conditions = [{ evaluator = { type = "gt"; params = [ 3600 ]; }; }]; refId = "C"; };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "15m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Collecteur backup Daisy trop ancien";
              description = "Le collecteur n'a pas produit de métriques depuis plus d'une heure alors que Daisy est joignable.";
            };
          }
          # 9a.1. Snapshot Daisy totalement échoué (critical → email + telegram)
          {
            uid = "daisy-backup-snapshot-failed";
            title = "Daisy backup snapshot failed";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''daisy_backup_outcome{host="daisy",outcome="failed",expected_state="active"} == 1'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 0.5 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "5m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Snapshot Daisy échoué : {{ $labels.app }} ({{ $labels.ct_host }})";
              description = "Le backup n'a pas produit de snapshot valide. Vérifier le service {{ $labels.service }} et l'artifact status.json.";
            };
          }
          # 9a.2. Snapshot réussi mais prune échoué (critical → email + telegram)
          {
            uid = "daisy-backup-prune-partial-failure";
            title = "Daisy snapshot succeeded but prune failed";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''daisy_backup_partial_failure{host="daisy",expected_state="active"} == 1'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 0.5 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "5m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Snapshot Daisy réussi, prune échoué : {{ $labels.app }} ({{ $labels.ct_host }})";
              description = "Les données sont protégées mais la rétention a échoué. Diagnostiquer les locks sans lancer d'unlock automatique.";
            };
          }
          # 9a.3. Verrou Restic Daisy ancien (critical → email + telegram)
          {
            uid = "daisy-restic-lock-stale";
            title = "Daisy Restic repository lock stale";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 7200; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(daisy_backup_repository_lock_count{host="daisy",expected_state="active"} > 0) and on(app,ct_host) (daisy_backup_oldest_lock_age_seconds{host="daisy",expected_state="active"} > 3600)'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 7200; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 7200; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 0.5 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "10m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Lock Restic ancien : {{ $labels.app }} ({{ $labels.ct_host }})";
              description = "Le diagnostic retient {{ $values.B }} lock(s) dont un âgé de plus d'une heure. Vérifier les processus avant toute remédiation gardée.";
            };
          }
          # 9a.4. Cache Restic Daisy non conforme ou excessif (warning → Slack)
          {
            uid = "daisy-restic-cache-noncompliant";
            title = "Daisy Restic cache noncompliant";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 3600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(
                    daisy_backup_shared_contract{host="daisy",expected_state="active"} == 1
                    and on(app,ct_host) (
                      daisy_backup_cache_present{host="daisy",expected_state="active"} == 0
                      or daisy_backup_cache_mode_compliant{host="daisy",expected_state="active"} == 0
                      or daisy_backup_cache_owner_compliant{host="daisy",expected_state="active"} == 0
                      or daisy_backup_cache_size_bytes{host="daisy",expected_state="active"} > 1073741824
                    )
                  )'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 3600; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 3600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 0.5 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "30m";
            labels = { severity = "warning"; area = "backup"; };
            annotations = {
              summary = "Cache Restic à vérifier : {{ $labels.app }} ({{ $labels.ct_host }})";
              description = "Le cache est absent, mal permissionné ou dépasse 1 GiB. Inspecter avant tout nettoyage explicite; ne jamais supprimer automatiquement.";
            };
          }
          # 9a.5. Artifact backup Daisy absent ou trop ancien (critical → email + telegram)
          {
            uid = "daisy-backup-status-stale";
            title = "Daisy backup status artifact stale";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(
                    daisy_backup_status_artifact_present{host="daisy",expected_state="active"} == 0
                    or (time() - daisy_backup_status_artifact_mtime_seconds{host="daisy",expected_state="active"} > 129600)
                  )
                  and on(app,ct_host) (daisy_backup_shared_contract{host="daisy",expected_state="active"} == 1)
                  and on(app,ct_host) (daisy_backup_check_success{host="daisy",expected_state="active"} == 1)'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 0.5 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "15m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Artifact backup absent ou ancien : {{ $labels.app }} ({{ $labels.ct_host }})";
              description = "Le CT est observable mais son status.json est absent ou âgé de plus de 36 heures.";
            };
          }
          # 9b. Backup workload Crocus non conforme (critical → email + telegram)
          {
            uid = "crocus-backup-noncompliant";
            title = "Crocus workload backup noncompliant";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(
                    crocus_backup_service_failed{host="crocus"} == 1
                    or (crocus_backup_timer_active{host="crocus"} == 0 and crocus_backup_expected_active{host="crocus"} == 1)
                    or (crocus_backup_check_success{host="crocus"} == 0 and crocus_backup_paused{host="crocus"} == 0)
                  )'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 0.5 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "10m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Backup Crocus non conforme : {{ $labels.app }} ({{ $labels.ct_host }})";
              description = "Le backup {{ $labels.app }} du CT {{ $labels.ct_host }} (CTID {{ $labels.ctid }}) est en échec, inactif ou invisible pour le collecteur Crocus.";
            };
          }
          # 9c. Backup workload Crocus trop ancien (critical → email + telegram)
          {
            uid = "crocus-backup-stale";
            title = "Crocus workload backup stale";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(
                    (time() - crocus_backup_timer_last_trigger_seconds{host="crocus"})
                    and crocus_backup_timer_last_trigger_seconds{host="crocus"} > 0
                    and crocus_backup_expected_active{host="crocus"} == 1
                  )'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 129600 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "10m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Backup Crocus trop ancien : {{ $labels.app }} ({{ $labels.ct_host }})";
              description = "Le timer {{ $labels.timer }} du CT {{ $labels.ct_host }} n'a pas déclenché depuis {{ $values.B }} secondes (> 36h).";
            };
          }
          # 9d. Collecteur backup Crocus muet (critical → email + telegram)
          {
            uid = "crocus-backup-collector-stale";
            title = "Crocus backup collector stale";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(time() - crocus_backup_status_collector_last_run_seconds{host="crocus"}) or ((up{job="node",host="crocus"} == 1) * 999999 unless on(host) crocus_backup_status_collector_last_run_seconds{host="crocus"})'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 3600 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "15m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Collecteur backup Crocus muet";
              description = "crocus-backup-status-metrics n'a pas publié depuis {{ $values.B }} secondes (> 1h) ou sa métrique manque alors que Crocus est joignable.";
            };
          }
          # 10. Trop de snapshots Restic sur Poppy (critical → email + telegram)
          {
            uid = "restic-snapshots-count-high";
            title = "Restic snapshots count too high";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''restic_snapshots_count{host="poppy",repo=~"garage|twenty|imagia|brand|oss|memos|inspiration"}'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 8 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "30m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Trop de snapshots Restic pour {{ $labels.repo }} sur Poppy";
              description = "Le repo {{ $labels.repo }} expose {{ $values.B }} snapshots (> 8). Vérifier le prune Restic.";
            };
          }
          # 11. Collecte snapshots Restic en échec (critical → email + telegram)
          {
            uid = "restic-snapshots-scrape-failed";
            title = "Restic snapshots scrape failed";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''restic_snapshots_scrape_success{host="poppy",repo=~"garage|twenty|imagia|memos|inspiration"}'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "lt"; params = [ 0.5 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "15m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Collecte snapshots Restic échouée pour {{ $labels.repo }} sur Poppy";
              description = "Le collecteur Restic snapshots n'arrive plus à lire le repo {{ $labels.repo }} depuis au moins 15 minutes.";
            };
          }
          # 12. Collecte snapshots Restic trop ancienne (critical → email + telegram)
          {
            uid = "restic-snapshots-collector-stale";
            title = "Restic snapshots collector stale";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''(time() - restic_snapshots_metrics_last_run_seconds{host="poppy"}) or ((up{job="node",host="poppy"} == 1) * 999999 unless on(host) restic_snapshots_metrics_last_run_seconds{host="poppy"})'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "reduce";
                  expression = "A";
                  reducer = "last";
                  refId = "B";
                };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 172800; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 129600 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "15m";
            labels = { severity = "critical"; area = "backup"; };
            annotations = {
              summary = "Collecte snapshots Restic trop ancienne sur Poppy";
              description = "Le collecteur Restic snapshots n'a pas tourné depuis {{ $values.B }} secondes (> 36h) ou sa métrique manque alors que Poppy est joignable.";
            };
          }
          # 13. Croissance mémoire du PID 1 d'Anemone (critical)
          {
            uid = "anemone-systemd-pid1-memory-high";
            title = "Anemone systemd PID 1 memory high";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''anemone_systemd_pid1_resident_bytes{host="daisy",guest="anemone"}'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 268435456 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "5m";
            labels = { severity = "critical"; area = "anemone"; };
            annotations = {
              summary = "Le PID 1 d'Anemone dépasse 256 Mio";
              description = "systemd dans Anemone utilise {{ $values.B }} octets. Examiner immédiatement les boucles de redémarrage avant un nouvel OOM.";
            };
          }
          # 14. Redémarrages répétés du canal Telegram (warning)
          {
            uid = "anemone-pi-telegram-restart-storm";
            title = "Anemone Telegram restart storm";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 1800; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''increase(anemone_pi_telegram_restarts_total{host="daisy",guest="anemone"}[30m])'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 1800; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 1800; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 2 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "2m";
            labels = { severity = "warning"; area = "anemone"; };
            annotations = {
              summary = "Le canal Telegram d'Anemone redémarre fréquemment";
              description = "pi-telegram-channel.service a redémarré {{ $values.B }} fois en 30 minutes. Vérifier le polling Telegram et les erreurs réseau/JSON.";
            };
          }
          # 15. Collecteur Anemone indisponible (critical)
          {
            uid = "anemone-health-unavailable";
            title = "Anemone health collector unavailable";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''max(((1 - anemone_health_check_success{host="daisy",guest="anemone"}) * 600) + on(host,guest,ctid) (time() - anemone_health_collector_last_run_seconds{host="daisy",guest="anemone"}))'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 600; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 300 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "Alerting";
            execErrState = "Error";
            for = "5m";
            labels = { severity = "critical"; area = "anemone"; };
            annotations = {
              summary = "Le collecteur de santé Anemone est indisponible";
              description = "Daisy n'inspecte plus Anemone depuis cinq minutes ou la dernière métrique remonte à plus de cinq minutes.";
            };
          }
          # 16. Canal Telegram durablement indisponible (critical)
          {
            uid = "anemone-pi-telegram-unavailable";
            title = "Anemone Telegram unavailable";
            condition = "C";
            data = [
              {
                refId = "A";
                relativeTimeRange = { from = 900; to = 0; };
                datasourceUid = "victoriametrics";
                model = {
                  editorMode = "code";
                  expr = ''1 - anemone_pi_telegram_active{host="daisy",guest="anemone"}'';
                  instant = true;
                  refId = "A";
                };
              }
              {
                refId = "B";
                relativeTimeRange = { from = 900; to = 0; };
                datasourceUid = "__expr__";
                model = { type = "reduce"; expression = "A"; reducer = "last"; refId = "B"; };
              }
              {
                refId = "C";
                relativeTimeRange = { from = 900; to = 0; };
                datasourceUid = "__expr__";
                model = {
                  type = "threshold";
                  expression = "B";
                  conditions = [{ evaluator = { type = "gt"; params = [ 0 ]; }; }];
                  refId = "C";
                };
              }
            ];
            noDataState = "OK";
            execErrState = "Error";
            for = "10m";
            labels = { severity = "critical"; area = "anemone"; };
            annotations = {
              summary = "Le canal Telegram d'Anemone reste indisponible";
              description = "pi-telegram-channel.service est inactif depuis dix minutes, au-delà de son backoff systemd maximal de cinq minutes.";
            };
          }
        ];
      }];
    };
  };

  # ==========================================================================
  # Rapport hebdomadaire backups (email + Telegram)
  # ==========================================================================
  systemd.services.backup-weekly-report = {
    description = "Weekly infra backup report";
    after = [ "network-online.target" "victoriametrics.service" "grafana.service" ];
    wants = [ "network-online.target" "victoriametrics.service" "grafana.service" ];
    serviceConfig = {
      Type = "oneshot";
      User = "root";
      ExecStart = "${backupWeeklyReport}/bin/backup-weekly-report --send";
    };
  };

  systemd.timers.backup-weekly-report = {
    description = "Weekly infra backup report timer";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun 09:00";
      RandomizedDelaySec = "15m";
      Persistent = true;
      Unit = "backup-weekly-report.service";
    };
  };

  environment.systemPackages = [ backupWeeklyReport ];

  # ==========================================================================
  # Tailscale Serve - HTTPS avec certs Tailscale pour Grafana
  # ========================================================================== 
  # `tailscale serve` expose Grafana en HTTPS avec des vrais certificats
  # Accessible sur https://host.tailnet.example
  systemd.services.tailscale-serve-grafana = {
    description = "Tailscale Serve for Grafana";
    after = [ "tailscaled.service" "grafana.service" ];
    wants = [ "tailscaled.service" "grafana.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure";
      RestartSec = "3s";
      ExecStartPre = "${pkgs.bash}/bin/bash -euc 'for i in {1..30}; do if ${config.services.tailscale.package}/bin/tailscale status --json 2>/dev/null | ${pkgs.jq}/bin/jq -r .BackendState | ${pkgs.gnugrep}/bin/grep -qx Running; then exit 0; fi; sleep 1; done; echo \"tailscaled not ready\" >&2; exit 1'";
      ExecStart = "${config.services.tailscale.package}/bin/tailscale serve --yes --bg --service=svc:grafana --https=443 http://localhost:3000";
      ExecStop = "-${config.services.tailscale.package}/bin/tailscale serve clear svc:grafana";
    };
  };

  # Firewall : ports ouverts uniquement sur Tailscale
  networking.firewall = {
    interfaces."tailscale0".allowedTCPPorts = [
      8428  # VictoriaMetrics
      3100  # Loki
    ];
  };
}
