#!/usr/bin/env bash
# Sample host pressure over a fixed window without depending on Kubernetes.
set -euo pipefail

seconds=${1:-60}
if (( $# > 1 )) || [[ ! $seconds =~ ^[1-9][0-9]*$ ]]; then
  printf 'Usage: %s [positive sample duration in seconds]\n' "${0##*/}" >&2
  exit 2
fi
if [[ ! -r /proc/pressure/io || ! -r /proc/pressure/memory ]]; then
  printf 'Linux host PSI is unavailable. Run this on the Pi.\n' >&2
  exit 1
fi

snapshot() {
  awk '
    FILENAME == "/proc/uptime" { print "uptime", $1 }
    FILENAME == "/proc/vmstat" && $1 ~ /^(workingset_refault_file|oom_kill)$/ {
      print $1, $2
    }
    FILENAME ~ /^\/proc\/pressure\// {
      resource = FILENAME
      sub(/^.*\//, "", resource)
      for (i = 2; i <= NF; i++) {
        if ($i ~ /^total=/) {
          split($i, field, "=")
          print resource "_" $1, field[2]
        }
      }
    }
  ' /proc/uptime /proc/pressure/io /proc/pressure/memory /proc/vmstat
}

printf 'Host %s at %s\n' "$(hostname)" "$(date -Is)"
free -m
swapon --show
before=$(snapshot)
sleep "$seconds"
after=$(snapshot)
printf '%s\n---\n%s\n' "$before" "$after" |
  awk '
    $0 == "---" { second = 1; next }
    second { after[$1] = $2; next }
    { before[$1] = $2 }
    END {
      elapsed = after["uptime"] - before["uptime"]
      printf "\nWindow %.2fs\n", elapsed
      n = split("io_some io_full memory_some memory_full", metrics)
      for (i = 1; i <= n; i++) {
        key = metrics[i]
        if (key in before && key in after) {
          printf "%-13s %6.2f%%\n", key, (after[key] - before[key]) / (elapsed * 10000)
        }
      }
      if ("workingset_refault_file" in before && "workingset_refault_file" in after) {
        printf "File cache refaults: %.0f pages/s\n", (after["workingset_refault_file"] - before["workingset_refault_file"]) / elapsed
      }
      if ("oom_kill" in before && "oom_kill" in after) {
        printf "OOM kills: %.0f\n", after["oom_kill"] - before["oom_kill"]
      }
    }
  '
