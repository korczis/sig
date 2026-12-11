# MeiliSearch configuration for Sig OSINT Platform with Vector Search
# Usage: nixos-rebuild switch --flake .#sig-osint

{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.services.sig-meilisearch;
  meilisearchConfig = pkgs.writeText "meilisearch.toml" ''
    # MeiliSearch Configuration for Sig OSINT Platform
    # Vector search enabled for semantic OSINT capabilities

    # Server settings
    http_addr = "${cfg.listenAddress}:${toString cfg.listenPort}"
    env = "${cfg.environment}"

    # Database settings
    db_path = "${cfg.dataDir}/data"

    # Logging
    log_level = "${cfg.logLevel}"

    # Import settings
    http_payload_size_limit = "${cfg.maxPayloadSize}"
    max_index_size = "${cfg.maxIndexSize}"

    # Search settings
    max_sort_facet_values_per_facet = 1000

    # Experimental features (required for vector search)
    experimental_enable_vector_store = true
    experimental_enable_metrics = true

    # Memory settings
    max_indexing_memory = "${cfg.maxIndexingMemory}"
    max_indexing_threads = ${toString cfg.maxIndexingThreads}

    # Snapshot settings
    schedule_snapshot = ${boolToString cfg.enableSnapshots}
    snapshot_dir = "${cfg.dataDir}/snapshots"

    # Dump settings
    dump_dir = "${cfg.dataDir}/dumps"

    ${optionalString (cfg.masterKey != null) ''
    # Security settings
    master_key = "${cfg.masterKey}"
    ''}
  '';
in {
  options.services.sig-meilisearch = {
    enable = mkEnableOption "Sig OSINT MeiliSearch with vector search support";

    package = mkOption {
      type = types.package;
      default = pkgs.meilisearch;
      defaultText = literalExpression "pkgs.meilisearch";
      description = "MeiliSearch package to use";
    };

    listenAddress = mkOption {
      type = types.str;
      default = "127.0.0.1";
      description = "Address on which MeiliSearch will listen";
    };

    listenPort = mkOption {
      type = types.port;
      default = 7700;
      description = "Port on which MeiliSearch will listen";
    };

    environment = mkOption {
      type = types.enum [ "development" "production" ];
      default = "production";
      description = "Environment mode for MeiliSearch";
    };

    dataDir = mkOption {
      type = types.path;
      default = "/var/lib/sig-meilisearch";
      description = "Directory to store MeiliSearch data";
    };

    logLevel = mkOption {
      type = types.enum [ "ERROR" "WARN" "INFO" "DEBUG" "TRACE" ];
      default = "INFO";
      description = "Log level for MeiliSearch";
    };

    masterKey = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Master key for MeiliSearch authentication (keep secret!)";
    };

    maxPayloadSize = mkOption {
      type = types.str;
      default = "200MB";
      description = "Maximum HTTP payload size";
    };

    maxIndexSize = mkOption {
      type = types.str;
      default = "10GB";
      description = "Maximum index size";
    };

    maxIndexingMemory = mkOption {
      type = types.str;
      default = "2GB";
      description = "Maximum memory for indexing";
    };

    maxIndexingThreads = mkOption {
      type = types.int;
      default = 4;
      description = "Maximum threads for indexing";
    };

    enableSnapshots = mkOption {
      type = types.bool;
      default = true;
      description = "Enable automatic snapshots";
    };

    user = mkOption {
      type = types.str;
      default = "sig-meilisearch";
      description = "User account under which MeiliSearch runs";
    };

    group = mkOption {
      type = types.str;
      default = "sig-meilisearch";
      description = "Group under which MeiliSearch runs";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = false;
      description = "Open firewall for MeiliSearch port";
    };
  };

  config = mkIf cfg.enable {
    # User and group
    users.users.${cfg.user} = {
      isSystemUser = true;
      group = cfg.group;
      home = cfg.dataDir;
      createHome = true;
      description = "Sig OSINT MeiliSearch user";
    };

    users.groups.${cfg.group} = {};

    # Systemd service
    systemd.services.sig-meilisearch = {
      description = "Sig OSINT MeiliSearch with Vector Search";
      documentation = [ "https://docs.meilisearch.com/" ];
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];

      environment = {
        MEILI_HTTP_ADDR = "${cfg.listenAddress}:${toString cfg.listenPort}";
        MEILI_DB_PATH = "${cfg.dataDir}/data";
        MEILI_LOG_LEVEL = cfg.logLevel;
        MEILI_ENV = cfg.environment;
        MEILI_EXPERIMENTAL_ENABLE_VECTOR_STORE = "true";
        MEILI_EXPERIMENTAL_ENABLE_METRICS = "true";
      } // optionalAttrs (cfg.masterKey != null) {
        MEILI_MASTER_KEY = cfg.masterKey;
      };

      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        Group = cfg.group;
        ExecStart = "${cfg.package}/bin/meilisearch --config-file-path=${meilisearchConfig}";
        Restart = "on-failure";
        RestartSec = 1;
        TimeoutSec = 3600;

        # Security settings
        NoNewPrivileges = true;
        LimitNOFILE = 65536;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        ReadWritePaths = cfg.dataDir;

        # Working directory
        WorkingDirectory = cfg.dataDir;

        # Logging
        StandardOutput = "journal";
        StandardError = "journal";
        SyslogIdentifier = "sig-meilisearch";
      };

      preStart = ''
        # Create necessary directories
        mkdir -p ${cfg.dataDir}/{data,snapshots,dumps}
        chown -R ${cfg.user}:${cfg.group} ${cfg.dataDir}
      '';
    };

    # Firewall
    networking.firewall.allowedTCPPorts = mkIf cfg.openFirewall [ cfg.listenPort ];

    # Log rotation
    services.logrotate.settings.sig-meilisearch = {
      files = "/var/log/journal/*sig-meilisearch*";
      frequency = "daily";
      rotate = 14;
      compress = true;
      delaycompress = true;
      missingok = true;
      notifempty = true;
    };

    # Monitoring and health checks
    systemd.services.sig-meilisearch-health = {
      description = "Sig OSINT MeiliSearch Health Check";
      after = [ "sig-meilisearch.service" ];
      wants = [ "sig-meilisearch.service" ];

      serviceConfig = {
        Type = "oneshot";
        User = "nobody";
        ExecStart = pkgs.writeShellScript "meilisearch-health-check" ''
          ${pkgs.curl}/bin/curl -f http://${cfg.listenAddress}:${toString cfg.listenPort}/health
        '';
      };
    };

    # Timer for periodic health checks
    systemd.timers.sig-meilisearch-health = {
      description = "Periodic health check for Sig OSINT MeiliSearch";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "minutely";
        Persistent = true;
      };
    };

    # Backup service
    systemd.services.sig-meilisearch-backup = mkIf cfg.enableSnapshots {
      description = "Sig OSINT MeiliSearch Backup";
      after = [ "sig-meilisearch.service" ];

      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        Group = cfg.group;
        ExecStart = pkgs.writeShellScript "meilisearch-backup" ''
          # Create snapshot via API
          ${pkgs.curl}/bin/curl -X POST http://${cfg.listenAddress}:${toString cfg.listenPort}/snapshots ${
            optionalString (cfg.masterKey != null) "-H 'Authorization: Bearer ${cfg.masterKey}'"
          }

          # Clean old snapshots (keep last 7 days)
          find ${cfg.dataDir}/snapshots -name "*.snapshot" -mtime +7 -delete
        '';
      };
    };

    # Daily backup timer
    systemd.timers.sig-meilisearch-backup = mkIf cfg.enableSnapshots {
      description = "Daily backup for Sig OSINT MeiliSearch";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "daily";
        Persistent = true;
      };
    };
  };
}

# Example configuration for /etc/nixos/configuration.nix:
#
# {
#   services.sig-meilisearch = {
#     enable = true;
#     listenAddress = "0.0.0.0";  # Only for development!
#     masterKey = "your-super-secret-master-key-here";
#     maxIndexingMemory = "4GB";
#     maxIndexingThreads = 8;
#     openFirewall = true;  # Only for development!
#   };
#
#   # Optional: Nginx reverse proxy
#   services.nginx = {
#     enable = true;
#     virtualHosts."search.yourdomain.com" = {
#       enableACME = true;
#       forceSSL = true;
#       locations."/" = {
#         proxyPass = "http://127.0.0.1:7700";
#         proxyWebsockets = true;
#         extraConfig = ''
#           proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
#           proxy_set_header X-Forwarded-Proto $scheme;
#           proxy_set_header Host $host;
#           client_max_body_size 200M;
#         '';
#       };
#     };
#   };
# }