# k8s-dr

Restores the most important services of [k8s-ops](https://github.com/cypr0/k8s-ops) from their
backups on a single rented VM, for the day the Proxmox host is gone. Two providers are prepared, so
that one of them may be unavailable: [eos](https://docs.eoscloud.io) (netcup) and
[Hetzner Cloud](https://docs.hetzner.com/cloud/).

What comes back: **Nextcloud** (with Collabora, Whiteboard, full-text search, ClamAV),
**Paperless-ngx**, **n8n**, **Authentik** and the **Postgres** cluster behind them. Everything else
in k8s-ops, mail included, does not.

> **Status:** first drill on 2026-12-28 on Hetzner Cloud. Everything came back, after fixes that are
> now in this repository; see [docs/drills.md](docs/drills.md). An unattended run is still open.

## Two modes

| | `drill` | `emergency` |
|---|---|---|
| Purpose | rehearse while the live cluster runs | replace the live cluster |
| Public hostnames | untouched, access by port-forward | move here through the Cloudflare tunnel |
| Backups | read only | read the live ones, write its own next to them |
| n8n workflows | all switched off | run as in the backup |
| Internet access of the apps | blocked | as in k8s-ops |

Never run `emergency` while the live cluster is up.

## Two providers

| | `eos` | `hetzner` |
|---|---|---|
| VM | M4-16: 4 vCPU, 16 GB, Vienna | CPX42: 8 vCPU, 16 GB, Helsinki |
| Helps when | anything at Hetzner fails, the account included | the Proxmox server or its site fails |
| Does not help when | eos creates no VMs (seen on 2026-12-28; the platform is in a test phase and advises against critical use) | the Hetzner account itself is locked |

For a third provider, add `terraform/<name>/` with an `op.env` and the outputs `public_ip`,
`node_ip` and `install_disk`. It needs an x86 VM with 16 GB, Debian 13 and cloud-init.

## How it works

1. OpenTofu creates a Debian VM that boots straight into Talos. Both providers use the same way.
2. `just talos` installs a one-node Kubernetes cluster.
3. `just bootstrap <mode>` installs Cilium, CoreDNS, cert-manager and Flux.
4. Flux recovers Postgres from the Barman backup and restores the files from Velero. Each app
   starts only when its database and its files are complete.

The manifests are not copied. Flux reads them from k8s-ops and this repository only patches what
differs on one node without NFS. So app versions always match the backups. `kubernetes/base/ks`
lists every component by name; nothing new in k8s-ops ends up here by itself.

| Path | Content |
|---|---|
| `terraform/<provider>/` | VM, network and firewall |
| `talos/`, `bootstrap/` | the node and the first start |
| `kubernetes/base/` | components shared by both modes, with their patches |
| `kubernetes/clusters/` | the two modes |
| `kubernetes/guard/` | the drill's network lock |
| `kubernetes/restore/` | restores the files and compares them with the backup |
| `scripts/check.sh` | renders everything and asserts the guard rails (`just check`) |

Step by step: [docs/runbook.md](docs/runbook.md).
