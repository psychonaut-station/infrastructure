# Grafana dashboard for what Node Exporter Full lacks: memory and CPU per program (the
# process exporter's groups, which modules declare), restarts, failed units and the ZFS ARC.
let
  inherit (builtins) elemAt genList length;
  indexed = f: list: genList (i: f i (elemAt list i)) (length list);

  # The data source provisioned in ../grafana.nix
  datasource = {
    type = "prometheus";
    uid = "prometheus";
  };

  targets = indexed (i: q: {
    inherit datasource;
    refId = elemAt ["A" "B" "C" "D"] i;
    inherit (q) expr;
    legendFormat = q.legend;
  });

  timeseries = {
    title,
    description ? "",
    unit,
    gridPos,
    queries,
    stack ? false,
  }: {
    type = "timeseries";
    inherit title description datasource gridPos;
    targets = targets queries;
    fieldConfig = {
      defaults = {
        inherit unit;
        custom = {
          fillOpacity =
            if stack
            then 30
            else 10;
          stacking = {
            mode =
              if stack
              then "normal"
              else "none";
            group = "A";
          };
          showPoints = "never";
        };
      };
      overrides = [];
    };
    options = {
      legend = {
        displayMode = "list";
        placement = "bottom";
        showLegend = true;
      };
      tooltip = {
        mode = "multi";
        sort = "desc";
      };
    };
  };

  stat = {
    title,
    description ? "",
    unit,
    gridPos,
    queries,
    steps,
    # Shown when the query returns nothing
    noValue ? "No data",
    textMode ? "auto",
  }: {
    type = "stat";
    inherit title description datasource gridPos;
    targets = targets queries;
    fieldConfig = {
      defaults = {
        inherit unit noValue;
        color.mode = "thresholds";
        thresholds = {
          mode = "absolute";
          inherit steps;
        };
      };
      overrides = [];
    };
    options = {
      reduceOptions = {
        calcs = ["lastNotNull"];
        fields = "";
        values = false;
      };
      colorMode = "background";
      graphMode = "none";
      inherit textMode;
    };
  };

  perProgram = "{{groupname}}";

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
      title = "Free space in the pool";
      description = "Share of the ZFS pool that is free. All datasets share it.";
      unit = "percentunit";
      gridPos = {
        x = 18;
        y = 17;
        w = 6;
        h = 4;
      };
      queries = [
        {
          # node_exporter has no pool size, add up the datasets' data and the free space
          # they share. Leaves out snapshots and reservations, so it errs towards full.
          expr = ''
            max(node_filesystem_avail_bytes{fstype="zfs"})
            / (sum(node_filesystem_size_bytes{fstype="zfs"} - node_filesystem_avail_bytes{fstype="zfs"})
              + max(node_filesystem_avail_bytes{fstype="zfs"}))
          '';
          legend = "";
        }
      ];
      steps = [
        {
          color = "red";
          value = null;
        }
        {
          color = "orange";
          value = 0.1;
        }
        {
          color = "green";
          value = 0.2;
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
in {
  uid = "overview";
  title = "Overview";
  tags = ["overview"];
  schemaVersion = 39;
  editable = true;
  refresh = "1m";
  time = {
    from = "now-24h";
    to = "now";
  };
  panels = indexed (i: panel: panel // {id = i + 1;}) panels;
}
