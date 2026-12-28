# k8s-dr

Restores the most important services of [k8s-ops](https://github.com/cypr0/k8s-ops) from their
backups on a single rented VM at [eos](https://docs.eoscloud.io) (netcup), for the day the Proxmox
host is gone.

What comes back: **Nextcloud** (with Collabora, Whiteboard, full-text search, ClamAV),
**Paperless-ngx**, **n8n**, **Authentik** and the **Postgres** cluster behind them. Everything else
in k8s-ops, mail included, does not.

> **Status:** renders and passes `just check`. A restore on eos has not been run yet.

## Two modes

| | `drill` | `emergency` |
|---|---|---|
| Purpose | rehearse while the live cluster runs | replace the live cluster |
| Public hostnames | untouched, access by port-forward | move here through the Cloudflare tunnel |
| Backups | read only | read the live ones, write its own next to them |
| n8n workflows | all switched off | run as in the backup |
| Internet access of the apps | blocked | as in k8s-ops |

Never run `emergency` while the live cluster is up.

## How it works

1. OpenTofu creates a Debian VM that boots straight into Talos (eos offers no Talos image).
2. `just talos` installs a one-node Kubernetes cluster.
3. `just bootstrap <mode>` installs Cilium, CoreDNS, cert-manager and Flux.
4. Flux recovers Postgres from the Barman backup and restores the files from Velero. Each app
   starts only when its database and its files are complete.

The manifests are not copied. Flux reads them from k8s-ops and this repository only patches what
differs on one node without NFS. So app versions always match the backups. `kubernetes/base/ks`
lists every component by name; nothing new in k8s-ops ends up here by itself.

| Path | Content |
|---|---|
| `terraform/` | VM, network and firewall on eos |
| `talos/`, `bootstrap/` | the node and the first start |
| `kubernetes/base/` | components shared by both modes, with their patches |
| `kubernetes/clusters/` | the two modes |
| `kubernetes/guard/` | the drill's network lock |
| `kubernetes/restore/` | restores the files and compares them with the backup |
| `scripts/check.sh` | renders everything and asserts the guard rails (`just check`) |

Step by step: [docs/runbook.md](docs/runbook.md).
