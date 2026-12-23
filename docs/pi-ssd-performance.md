# Measure I/O pressure and trial ZRAM on the Pi

The incident sample reported roughly 240 MiB/s of SSD reads with 30 ms read
latency, while the file-cache refault counter increased by 374,938 pages in
about five seconds. High throughput can coexist with long I/O waits. Refaults
show that recently evicted file pages were needed again. The combination is
consistent with memory reclaim driving repeated reads. It takes a comparable
workload before and after each change to identify which services contribute.
[Linux pressure stall accounting](https://docs.kernel.org/accounting/psi.html)

## Production configuration on 23 December 2026

The Pi uses 945 MiB of LZ4 ZRAM for host processes. The live kubepods.slice
swap limit is zero until reboot. The kubelet NoSwap configuration is staged
for the next K3s start. Verify both after the next planned reboot using the
checks below. A two-minute trial of vm.page-cluster=0 showed no clear benefit,
so the original value of 3 was restored.

Prometheus drops apiserver, etcd and workqueue histogram buckets on the
kubernetes-nodes job after scraping. Counts, sums and Envoy histograms remain.
Compare scrape_samples_scraped with scrape_samples_post_metric_relabeling.
NodeIOStalls and NodeMemoryStalls evaluate full-stall time over three minutes
and fire after two minutes above 10% and 5% respectively. Check the Prometheus
alerts page directly while Alertmanager is scaled to zero.

## Measure and isolate monitoring

On the Pi, use the same test traffic and duration for each sample. Record
whether a rental comparison, backup, image pull, or database restore was active.
The sampler reads PSI totals directly over its window and works when Grafana
and the Kubernetes API are unavailable. Use `lsblk -o NAME,TRAN,ROTA,SIZE,MOUNTPOINTS`
to identify the actual device containing K3s and database data.

```bash
./scripts/sample-pi-pressure.sh 60
iostat -dxm -y 1 60   # Run concurrently in a second session if sysstat is installed.
```

Record read latency (`r_await`), average queue depth (`aqu-sz`), I/O and memory PSI,
refaults, OOM kills, and authenticated tile/API latency. Set the Kubernetes
context explicitly when collecting pod state:

```bash
KUBE_CONTEXT=raspberry-pi
kubectl --context="$KUBE_CONTEXT" get pods -A
kubectl --context="$KUBE_CONTEXT" get events -A --field-selector type=Warning
kubectl --context="$KUBE_CONTEXT" top pods -A --containers
kubectl --context="$KUBE_CONTEXT" -n monitoring describe pods -l 'app in (prometheus,grafana)'
```

For a reversible isolation test, record both Deployment replica counts and
list the Flux Kustomizations with `flux --context="$KUBE_CONTEXT" get kustomizations`.
Record the suspension state of `monitoring` and the parent `flux-system` if it
exists. Suspend the parent first when present and active, then suspend the
monitoring bundle if active, so reconciliation does not undo the temporary
scale:

```bash
flux --context="$KUBE_CONTEXT" suspend kustomization flux-system  # Only when present and active.
flux --context="$KUBE_CONTEXT" suspend kustomization monitoring   # Only when active.
kubectl --context="$KUBE_CONTEXT" -n monitoring scale deployment grafana --replicas=0
```

Wait until Grafana's pod has terminated, then take another sample. If a
separate Prometheus test is needed, scale `prometheus` to zero with the same
command and sample again after it terminates. That pauses new samples and
Prometheus rule evaluation. Restore both original replica counts, then resume
only the bundles suspended for this test, child first and parent second.
Check both rollouts after recovery. Keep the comparison short to minimize
monitoring downtime.

## Trial host-only ZRAM

Trial this after the workload changes have settled, during a maintenance
window with console or LAN access. It requires a K3s restart on this
single-node cluster. Check that the host uses cgroup v2, K3s is at least v1.32,
there is no existing swap manager or active swap, and there is no conflicting
kubelet `fail-swap-on`, config override or higher-priority drop-in. Resolve any
conflict before installing the files. If K3s uses a custom data directory, use
its actual kubelet configuration directory.
[K3s kubelet configuration](https://docs.k3s.io/installation/configuration#kubelet-configuration-files)

The staged defaults use LZ4 with a logical device size of one quarter of RAM,
up to 1 GiB. Kubelet continues to keep Pods in physical memory with `NoSwap`.
Host services can use ZRAM and compressed pages still consume physical RAM.
Measure the result before evaluating pod swap.
[Kubernetes swap management](https://kubernetes.io/docs/concepts/cluster-administration/swap-memory-management/)

```bash
stat -fc %T /sys/fs/cgroup
sudo k3s --version
swapon --show
sudo modprobe zram
sudo apt install systemd-zram-generator
```

Use the following paths for the standard K3s install. Check for existing files
at the destinations and preserve them if present. Restart K3s and verify node
health before enabling the swap device.

```bash
sudo install -m 0644 operations/pi-host/90-pi-zram.conf \
  /var/lib/rancher/k3s/agent/etc/kubelet.conf.d/90-pi-zram.conf
sudo systemctl restart k3s
sudo k3s kubectl --context=default wait --for=condition=Ready node/raspberrypi --timeout=120s
sudo install -Dm0644 operations/pi-host/zram-generator.conf \
  /etc/systemd/zram-generator.conf.d/90-pi-zram.conf
sudo systemctl daemon-reload
sudo systemctl start dev-zram0.swap
swapon --show
zramctl
./scripts/sample-pi-pressure.sh 60
```

Check the node and authenticated application routes again. Compare I/O and
memory PSI, cache refaults, p95 tile/API latency, OOM and pod restart counts
over peak traffic and a full rental/backup cycle. Recheck `swapon --show` after
the next planned host reboot.

To roll back, first confirm the host can fit the swapped pages back into RAM.
If headroom is low, relieve load before stopping the swap. Stop
`dev-zram0.swap` and verify it is absent from `swapon --show`. Remove or restore
the two drop-ins, run `sudo systemctl daemon-reload`, then restart K3s and
confirm node readiness.
[ZRAM generator configuration](https://github.com/systemd/zram-generator/blob/main/zram-generator.conf.example)
