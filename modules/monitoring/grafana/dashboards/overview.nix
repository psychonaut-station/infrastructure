# Grafana dashboard for what Node Exporter Full lacks: memory and CPU per program (the
# process exporter's groups, which modules declare), restarts, failed units and the ZFS ARC.
let
  inherit (import ../../../../lib/dashboards.nix) dashboard timeseries stat;

  perProgram = "{{groupname}}";
  # The data in the ZFS datasets, without the bind mounts of persisted directories
  poolUsed = ''sum(node_filesystem_size_bytes{fstype="zfs"} - node_filesystem_avail_bytes{fstype="zfs"})'';

  panels = [
    (timeseries {
      title = "Memory per program";
      description = "Resident memory. Stacked, so the top line is the total.";
      unit = "bytes";
      gridPos = {
        x = 0;
        y = 0;
        w = 12;
        h = 9;
      };
      stack = true;
      queries = [
        {
          expr = ''namedprocess_namegroup_memory_bytes{memtype="resident"}'';
          legend = perProgram;
        }
      ];
    })
    (timeseries {
      title = "CPU per program";
      description = "100% is one full core.";
      unit = "percentunit";
      gridPos = {
        x = 12;
        y = 0;
        w = 12;
        h = 9;
      };
      stack = true;
      queries = [
        {
          expr = "sum by (groupname) (rate(namedprocess_namegroup_cpu_seconds_total[$__rate_interval]))";
          legend = perProgram;
        }
      ];
    })
    (timeseries {
      title = "Host memory";
      description = "Available memory does not count the ZFS ARC, which shrinks when programs need the memory.";
      unit = "bytes";
      gridPos = {
        x = 0;
        y = 9;
        w = 12;
        h = 8;
      };
      queries = [
        {
          expr = "node_memory_MemAvailable_bytes";
          legend = "available";
        }
        {
          expr = "node_zfs_arc_size";
          legend = "ZFS ARC";
        }
        {
          expr = "node_memory_SwapTotal_bytes - node_memory_SwapFree_bytes";
          legend = "swap used";
        }
      ];
    })
    (timeseries {
      title = "Swap per program";
      unit = "bytes";
      gridPos = {
        x = 12;
        y = 9;
        w = 12;
        h = 8;
      };
      stack = true;
      queries = [
        {
          expr = ''namedprocess_namegroup_memory_bytes{memtype="swapped"}'';
          legend = perProgram;
        }
      ];
    })
    (timeseries {
      title = "Uptime";
      description = "Per program group, except \"other\". Drops to zero when the program restarts, and disappears while it is not running.";
      unit = "s";
      gridPos = {
        x = 0;
        y = 17;
        w = 12;
        h = 8;
      };
      queries = [
        {
          expr = ''(time() - namedprocess_namegroup_oldest_start_time_seconds{groupname!="other"}) and (namedprocess_namegroup_num_procs > 0)'';
          legend = perProgram;
        }
      ];
    })
    (stat {
      title = "Failed units";
      description = "`systemctl --failed` on the host lists them.";
      unit = "none";
      gridPos = {
        x = 12;
        y = 17;
        w = 6;
        h = 4;
      };
      queries = [
        {
          expr = ''count(node_systemd_unit_state{state="failed"} == 1) or vector(0)'';
          legend = "";
        }
      ];
      steps = [
        {
          color = "green";
          value = null;
        }
        {
          color = "red";
          value = 1;
        }
      ];
    })
    (stat {
      title = "Disk usage";
      description = "The ZFS pool as its datasets see it: the data in them, and that data plus the free space they share. Used reaches total when the datasets cannot write anymore; snapshots and reservations take space but count in neither. Used turns orange above 80% of total, red above 90%.";
      unit = "bytes";
      gridPos = {
        x = 18;
        y = 17;
        w = 6;
        h = 4;
      };
      queries = [
        {
          expr = poolUsed;
          legend = "used";
        }
        {
          # node_exporter has no pool size
          expr = "${poolUsed} + max(node_filesystem_avail_bytes{fstype=\"zfs\"})";
          legend = "total";
        }
      ];
      textMode = "value_and_name";
      colorMode = "value";
      # Colors "used" by its share of "total", the largest value in the panel
      thresholdsMode = "percentage";
      min = 0;
      steps = [
        {
          color = "green";
          value = null;
        }
        {
          color = "orange";
          value = 80;
        }
        {
          color = "red";
          value = 90;
        }
      ];
      overrides = [
        {
          matcher = {
            id = "byName";
            options = "total";
          };
          properties = [
            {
              id = "color";
              value = {
                mode = "fixed";
                fixedColor = "text";
              };
            }
          ];
        }
      ];
    })
    (stat {
      title = "Service restarts (24h)";
      description = "Restarts systemd made by itself (Restart=), for example after a crash. A manual `systemctl restart` does not count.";
      unit = "none";
      gridPos = {
        x = 12;
        y = 21;
        w = 12;
        h = 4;
      };
      queries = [
        {
          expr = "round(increase(node_systemd_service_restart_total[24h])) > 0";
          legend = "{{name}}";
        }
      ];
      noValue = "0";
      textMode = "value_and_name";
      steps = [
        {
          color = "green";
          value = null;
        }
        {
          color = "orange";
          value = 1;
        }
      ];
    })
  ];
in
  dashboard {
    uid = "overview";
    title = "Overview";
    tags = ["overview"];
    inherit panels;
  }
