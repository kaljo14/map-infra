# Pi address changes and recovery

On 23 December 2026 the single Pi moved from 192.168.100.29 to 192.168.100.6. K3s still advertised the previous address. CoreDNS and Traefik lost API access and the frontend could not resolve places-scraper. The public map returned 404.

## Current setup

K3s detects the address on startup. Keep the static node-ip entry out of /etc/rancher/k3s/config.yaml. The Pi uses DHCP on eth0 and Avahi advertises raspberrypi.local. The Mac uses that name for the API endpoint and verifies the certificate against its raspberrypi DNS name with the original cluster CA.

The [systemd files](../operations/pi-network/) record the IPv4 address after K3s starts. A one-minute timer checks for a change while K3s is active. It requires a default route and the same new address after 15 seconds before restarting K3s. A temporary disconnect or a stopped service requires no action. The control plane can be unavailable briefly during a restart. The current unit uses KillMode=process. Never use k3s-killall for an address change.

Run the simulation with `sh operations/pi-network/test-address.sh`. On this Pi the following files are installed as root.

| Source | Destination |
| --- | --- |
| k3s-address | /usr/local/sbin/k3s-address (0755) |
| record-address.conf | /etc/systemd/system/k3s.service.d/record-address.conf |
| k3s-address.service and k3s-address.timer | /etc/systemd/system/ |

After installation reload systemd, restart K3s once for automatic address detection, verify the recorded address in /run/k3s-ethernet-ip and enable the timer. Verify the [database recovery prerequisites](postgresql.md) before any operation that could replace PostgreSQL. To disable the address check, run `sudo systemctl disable --now k3s-address.timer`. Keep automatic startup detection enabled.

## Verify from the Mac

```sh
kubectl --context=raspberry-pi get nodes -o wide
kubectl --context=raspberry-pi -n default get endpointslice -l kubernetes.io/service-name=kubernetes
kubectl --context=raspberry-pi -n lonctus get deployment frontend martin places-scraper
```

Compare the node and API addresses to the Pi's eth0 address. Check CoreDNS, Traefik and Flux readiness and test the signed-in map and monitor. During recovery a temporary node-local EndpointSlice routed the API to the correct address. Once automatic detection worked, the original Cluster traffic policy was restored and the temporary slice removed. PostgreSQL retained the same pod and restart count.
