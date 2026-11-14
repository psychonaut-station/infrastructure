# Grafana dashboard for TGS's own metrics (General:PrometheusPort): the game it runs,
# then TGS itself. Per-instance metrics carry the instance_name label.
let
  inherit (import ../monitoring/dashboards/lib.nix) dashboard line row timeseries stat stateTimeline;

  perInstance = "{{instance_name}}";

  # tgs_watchdog_status, the order of TGS's WatchdogStatus enum (its HELP text lists
  # them out of order: 0 Offline, 2 Online, 1 Restoring, 3 Delayed Restart)
  watchdogStatus = [
    {
      value = 0;
      text = "Offline";
      color = "red";
    }
    {
      value = 1;
      text = "Restoring";
      color = "orange";
    }
    {
      value = 2;
      text = "Online";
      color = "green";
    }
    {
      value = 3;
      text = "Delayed restart";
      color = "orange";
    }
  ];

  # aspnetcore_healthcheck_status
  healthStatus = [
    {
      value = 0;
      text = "Unhealthy";
      color = "red";
    }
    {
      value = 0.5;
      text = "Degraded";
      color = "orange";
    }
    {
      value = 1;
      text = "Healthy";
      color = "green";
    }
  ];

  neutral = [
    {
      color = "blue";
      value = null;
    }
  ];
  # Green at zero, from 1 on the given color
  zeroIsGood = color: [
    {
      color = "green";
      value = null;
    }
    {
      inherit color;
      value = 1;
    }
  ];

  # Counted over the time range picked in Grafana
  inRange = metric: "sum(round(increase(${metric}[$__range])))";
in
  dashboard {
    uid = "tgstation-server";
    title = "tgstation-server";
    tags = ["tgstation-server"];
    panels =
      [
        (row {
          title = "Game";
          y = 0;
        })
      ]
      ++ line 1 4 [
        {
          w = 8;
          panel = stat {
            title = "Game";
            description = "The watchdog's state for each instance.";
            unit = "none";
            queries = [
              {
                expr = "tgs_watchdog_status";
                legend = perInstance;
              }
            ];
            mappings = watchdogStatus;
            textMode = "value_and_name";
            steps = neutral;
          };
        }
        {
          w = 4;
          panel = stat {
            title = "Online instances";
            description = "An instance that is not online publishes no game metrics, so the panels above stay empty for it.";
            unit = "none";
            queries = [
              {
                expr = "tgs_online_instances";
                legend = "";
              }
            ];
            steps = [
              {
                color = "red";
                value = null;
              }
              {
                color = "green";
                value = 1;
              }
            ];
          };
        }
        {
          w = 8;
          panel = stat {
            title = "Session started";
            description = "When TGS last launched DreamDaemon. Empty after TGS reattached to a running DreamDaemon (a TGS restart or reload), until it launches one again.";
            unit = "dateTimeFromNow";
            queries = [
              {
                expr = "tgs_session_start_time * 1000 > 0";
                legend = perInstance;
              }
            ];
            textMode = "value_and_name";
            steps = neutral;
          };
        }
        {
          w = 4;
          panel = stat {
            title = "Sessions launched";
            description = "DreamDaemon processes TGS started in the time range. More than one means the game was restarted.";
            unit = "none";
            queries = [
              {
                expr = inRange "tgs_sessions_launched";
                legend = "";
              }
            ];
            steps = neutral;
          };
        }
      ]
      ++ line 5 4 [
        {
          w = 8;
          panel = stat {
            title = "Deployments";
            description = "Attempted in the time range. More than successful and failed together means some were cancelled.";
            unit = "none";
            queries = [
              {
                expr = inRange "tgs_total_deployments";
                legend = "";
              }
            ];
            steps = neutral;
          };
        }
        {
          w = 8;
          panel = stat {
            title = "Successful deployments";
            description = "In the time range.";
            unit = "none";
            queries = [
              {
                expr = inRange "tgs_successful_deployments";
                legend = "";
              }
            ];
            steps = neutral;
          };
        }
        {
          w = 8;
          panel = stat {
            title = "Failed deployments";
            description = "In the time range. The job's output is in TGS's log.";
            unit = "none";
            queries = [
              {
                expr = inRange "tgs_failed_deployments";
                legend = "";
              }
            ];
            steps = zeroIsGood "red";
          };
        }
      ]
      ++ line 9 5 [
        {
          w = 24;
          panel = stateTimeline {
            title = "Game over time";
            queries = [
              {
                expr = "tgs_watchdog_status";
                legend = perInstance;
              }
            ];
            mappings = watchdogStatus;
          };
        }
      ]
      ++ line 14 8 [
        {
          w = 8;
          panel = timeseries {
            title = "Game memory";
            description = "DreamDaemon's private memory, as TGS sees it.";
            unit = "bytes";
            queries = [
              {
                expr = "tgs_game_ram_usage";
                legend = perInstance;
              }
            ];
          };
        }
        {
          w = 8;
          panel = timeseries {
            title = "Game CPU";
            description = "TGS's estimate for DreamDaemon, from 0 to 1. Far too low while TGS is reattached to a DreamDaemon it did not launch.";
            unit = "percentunit";
            queries = [
              {
                expr = "tgs_game_cpu_usage";
                legend = perInstance;
              }
            ];
          };
        }
        {
          w = 8;
          panel = timeseries {
            title = "TGS jobs running";
            description = "Clones, deployments, updates and other jobs, across all instances.";
            unit = "none";
            queries = [
              {
                expr = "tgs_jobs_running";
                legend = "jobs";
              }
            ];
          };
        }
      ]
      ++ [
        (row {
          title = "TGS";
          y = 22;
        })
      ]
      ++ line 23 4 [
        {
          w = 8;
          panel = stat {
            title = "Health";
            description = "TGS's own health checks, such as its database connection.";
            unit = "none";
            queries = [
              {
                expr = "aspnetcore_healthcheck_status";
                legend = "{{name}}";
              }
            ];
            mappings = healthStatus;
            textMode = "value_and_name";
            steps = neutral;
          };
        }
        {
          w = 8;
          panel = stat {
            title = "Exceptions";
            description = "Thrown by TGS in the time range. Counts exceptions TGS catches itself, so it is never zero: one per DreamDaemon health check (every minute by default) and a few per control panel login. Only more than that is worth a look in its log.";
            unit = "none";
            queries = [
              {
                expr = inRange "system_runtime_exception_count_total";
                legend = "";
              }
            ];
            steps = neutral;
          };
        }
        {
          w = 8;
          panel = stat {
            title = "API server errors";
            description = "Requests to the API and panel answered with a 5xx code in the time range.";
            unit = "none";
            queries = [
              {
                expr = inRange ''http_requests_received_total{code=~"5.."}'';
                legend = "";
              }
            ];
            noValue = "0";
            steps = zeroIsGood "orange";
          };
        }
      ]
      ++ line 27 8 [
        {
          w = 8;
          panel = timeseries {
            title = "TGS memory";
            description = "Working set of the TGS server process.";
            unit = "bytes";
            queries = [
              {
                expr = "process_working_set_bytes";
                legend = "TGS";
              }
            ];
          };
        }
        {
          w = 8;
          panel = timeseries {
            title = "TGS CPU";
            description = "The TGS server process, as a share of all cores.";
            unit = "percent";
            queries = [
              {
                expr = "system_runtime_cpu_usage";
                legend = "TGS";
              }
            ];
          };
        }
        {
          w = 8;
          panel = timeseries {
            title = "API requests";
            description = "Requests to the API and panel per second, by status code.";
            unit = "reqps";
            queries = [
              {
                expr = "sum by (code) (rate(http_requests_received_total[$__rate_interval]))";
                legend = "{{code}}";
              }
            ];
          };
        }
      ]
      ++ line 35 8 [
        {
          w = 12;
          panel = timeseries {
            title = "Exceptions per minute";
            description = "Counts exceptions TGS catches itself, so it is never zero: one per DreamDaemon health check (every minute by default) and a few per control panel login. Only more than that is worth a look in its log.";
            unit = "none";
            queries = [
              {
                expr = "rate(system_runtime_exception_count_total[$__rate_interval]) * 60";
                legend = "exceptions";
              }
            ];
          };
        }
        {
          w = 12;
          panel = timeseries {
            title = "Database connections";
            description = "TGS's MariaDB connection pool. Pending requests wait for a free connection.";
            unit = "none";
            queries = [
              {
                expr = "sum by (state) (mysqlconnector_db_client_connections_usage)";
                legend = "{{state}}";
              }
              {
                expr = "sum(mysqlconnector_db_client_connections_pending_requests)";
                legend = "pending requests";
              }
            ];
          };
        }
      ];
  }
