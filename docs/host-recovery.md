# Provision a replacement map host

The recovery path starts with a clean Ubuntu Server 24.04 LTS ARM64 or AMD64
machine, SSH access and a sudo-capable user. Use an SSD for K3s and database
volumes. The existing Pi's K3s version is pinned in the playbook, and its
Traefik NodePorts are reproduced on the new host. The server uses a fresh K3s
datastore. For recovery of an existing K3s datastore, retain the matching
server token and follow the [K3s backup and restore guide](https://docs.k3s.io/datastore/backup-restore).

## 1. Provision and verify the host

1. Install Ubuntu Server and configure key-based SSH. Verify the SSH host key
   through the console before accepting it. Allow SSH and Kubernetes API port
   6443 only from the management network. Permit outgoing access to release
   assets, package repositories, and container registries. On Raspberry Pi,
   check the [K3s kernel prerequisites](https://docs.k3s.io/installation/requirements?os=pi)
   if the memory controller is missing. This profile expects swap disabled at
   boot and keeps the packaged K3s local-path provisioner.
2. If the root filesystem is on the intended SSD, leave `map_storage_uuid`
   empty. For a separate, already formatted ext4 volume, identify its UUID
   with `lsblk -o NAME,SIZE,FSTYPE,UUID,MOUNTPOINTS` and enter it in inventory.
   Ansible mounts it at `/srv/map-data`, persists it in `/etc/fstab`, and makes
   K3s require the mount at boot. K3s and local-path volumes then live under
   `/srv/map-data/k3s`. Check the disk before provisioning since this choice is
   fixed for a given installation. If the disk is unavailable, Ubuntu can
   still boot for maintenance and K3s stays down until the intended filesystem
   is mounted. After resolving the disk issue, rerun the playbook.
3. From the repository root on the controller, create a private inventory
   outside the repository. Run the syntax check and provision the named host.
   Add `--ask-become-pass` if the account requires a sudo password.

   ```bash
   python3 -m venv .venv
   .venv/bin/pip install 'ansible-core>=2.19,<2.20'
   .venv/bin/ansible-galaxy collection install -r ansible/requirements.yml
   install -d -m 700 "$HOME/.config/map-infra"
   install -m 600 ansible/inventory.example.yml "$HOME/.config/map-infra/host-inventory.yml"
   ${EDITOR:-vi} "$HOME/.config/map-infra/host-inventory.yml"
   .venv/bin/ansible-playbook -i ansible/inventory.example.yml ansible/provision.yml --syntax-check
   .venv/bin/ansible-playbook -i "$HOME/.config/map-infra/host-inventory.yml" \
     ansible/provision.yml --limit map-replacement
   ```

4. Repeat the playbook. Expect no changes on the second run. For a rehearsal,
   reboot the replacement and rerun it to test service startup and persistent
   mounts. Verify that a pod can bind a disposable PVC, write a file to it, and
   read the file back after the reboot.
5. Transfer the replacement's admin kubeconfig over SSH into a private file.
   Set the API endpoint to the host's management IP, and rename its context.
   Use that explicit context for every command in the recovery.

   ```bash
   umask 077
   RECOVERY_SSH=ubuntu@replacement-management-ip
   RECOVERY_IP=replacement-management-ip
   export KUBECONFIG="$HOME/.config/map-infra/replacement-kubeconfig.yaml"
   ssh "$RECOVERY_SSH" sudo cat /etc/rancher/k3s/k3s.yaml > "$KUBECONFIG"
   kubectl --kubeconfig="$KUBECONFIG" config rename-context default map-replacement
   kubectl --kubeconfig="$KUBECONFIG" config set-cluster default --server="https://$RECOVERY_IP:6443"
   KUBE_CONTEXT=map-replacement
   kubectl --context="$KUBE_CONTEXT" get nodes -o wide
   ```

## 2. Restore data and reconcile Flux

1. Apply `infrastructure/namespaces` and the suspended
   `infrastructure/database/backups` bundle to the replacement with `kubectl
   --context="$KUBE_CONTEXT" apply -k` for each path. The suspended CronJob
   supplies the template for the one-off restore job. Prepare the recovery
   server and restore a selected snapshot using the
   [PostgreSQL recovery procedure](postgresql.md#5-restore-rehearsal-or-disaster-recovery).
   This requires the R2 endpoint and credentials, the restic password, a
   compatible restore image, and a known-good snapshot. Record the snapshot
   ID, age, restore time, and spatial and application data checks. Run any
   required migrations against the restored instance before exposing ingress.
2. Use private files or a password manager for the runtime credentials. The
   database connection strings must point to the replacement service. In a
   rehearsal, use credentials scoped to that environment. Keep the recovered
   database private. If using the `database-restore` server as the replacement
   backend, its supplied policy permits backup clients. Apply
   `operations/postgres-restore/lonctus-access.yaml` to allow GeoPulse and
   Martin on port 5432, and use the separate `rental-shadow-access.yaml` only
   when enabling the shadow job with a read-only role.

   | Namespace | Secret | Inputs |
   | --- | --- | --- |
   | `lonctus` | `places-scraper-secret` | `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB`, `POSTGRES_CONN_STRING` |
   | `lonctus` | `scraper-gg-secret` | `GOOGLE_PLACES_API_KEY` |
   | `lonctus` | `docs-clerk` | `NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY`, `CLERK_SECRET_KEY` |
   | `monitoring` | `grafana-admin` | `password` |
   | `monitoring` | `alertmanager-smtp` | `smtp-password` if SMTP is enabled |
   | `lonctus` | `rental-shadow` | `url` for the recovered read-only role, when enabling the shadow job |
   | `database` | `postgres-backup-storage` | R2 and restic credentials from the database runbook |
   | `database-restore`, `database` | `postgres-restore-auth` | `password` for the recovery bootstrap account |
   | Workload namespaces | Registry pull Secrets as required | Pull-only credentials for private images |

   For an env-file Secret, create it from a mode-0600 file outside Git, for
   example `kubectl --context="$KUBE_CONTEXT" -n lonctus create secret generic
   places-scraper-secret --from-env-file=/private/path/places.env`. Use the
   [deployment guide](../DEPLOYMENT.md#1-prepare-the-production-cluster) for the
   other prerequisites. Recreate Flux Git credentials through bootstrap.
3. For an isolated rehearsal use a separate GitOps source and keep external
   jobs suspended. For a production replacement use the existing
   [Flux bootstrap](../DEPLOYMENT.md#3-bootstrap-flux) against the explicit
   replacement context. This registers a deploy key and can write bootstrap
   configuration to GitHub. Verify Flux source and workload readiness. Keep
   backup schedules suspended until they point to the recovered serving
   database, or they may back up the wrong instance.

## 3. Verify ingress and cut over Cloudflare

1. Test the replacement origin through its management IPv4 address and the
   Traefik HTTP NodePort. For example, use `curl -sS -D - -o /dev/null -H
   'Host: lonctus.com' http://replacement-management-ip:31336/` and compare the
   response with the expected frontend behavior. For sign-in and tile tests,
   use a staging hostname with its own tunnel and compatible Clerk settings.
   Verify sign-in, a known nonempty Martin tile and the commercial rental API
   with expected restored data. Record the host, snapshot and results.
2. Install `cloudflared` using the [Cloudflare package repository](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/).
   For a remotely managed tunnel, retain the connector token in the password
   manager and use a root-only token file with `cloudflared tunnel run --token-file`
   in a systemd service. Use [Cloudflare's service setup](https://developers.cloudflare.com/tunnel/get-started/)
   and [run parameters](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/configure-tunnels/run-parameters/)
   for the installed version. For a locally managed tunnel, restore its
   credentials JSON and configuration instead.
3. In Cloudflare, inventory public hostnames and existing DNS records. For each
   map-related route being moved, target `http://<replacement-management-ip>:31336`,
   or `http://127.0.0.1:31336` only after verifying loopback reachability from the
   connector. Preserve the incoming hostname for Traefik. When using a separate
   tunnel, point the proxied hostname to that tunnel in Cloudflare DNS at cutover.
   On an existing shared tunnel, review all routes before starting a replacement
   connector. Two active connectors on the same tunnel may receive traffic.
4. After cutover, check public DNS, HTTPS, Clerk sign-in, a real tile and an
   authenticated rental request again. If a check fails and the original host
   is available, restore the previous Cloudflare route/DNS target and verify its
   service. Reconcile any writes accepted during the cutover before retrying.
