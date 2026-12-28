# k8s-dr

**Disaster recovery for a homelab Kubernetes cluster:** three commands turn an empty rented VM into a
working copy of the most important services, restored from their off-site backups. The first
unattended drill took 19 minutes.

This is the companion to [k8s-ops](https://github.com/cypr0/k8s-ops), my homelab cluster on Talos
Linux, managed with Flux. All of it runs on one Proxmox server. This repository is for the day that
server is gone, and for rehearsing that day while it still runs. Two providers are prepared, so that
one of them may be unavailable: [eos](https://docs.eoscloud.io) (netcup) and
[Hetzner Cloud](https://docs.hetzner.com/cloud/).

What comes back: **Nextcloud** (with Collabora, Whiteboard, full-text search, ClamAV),
**Paperless-ngx**, **n8n**, **Authentik** and the **Postgres** cluster behind them. Everything else
in k8s-ops, mail included, does not.

> **Status:** an unattended drill on Hetzner Cloud restored everything in 19 minutes on 2026-12-28; see
> [docs/drills.md](docs/drills.md). `emergency` mode and eos are still untested.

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

## Updates and releases

App versions follow k8s-ops. Renovate updates the rest: small updates merge once the checks pass, while
Talos, Kubernetes and whatever touches the VM or the data wait for a review. A release is published on
the first of each month if the checks pass. It is a snapshot for reference; a restore uses `main`.

## Borrowing from this

It restores my cluster, so it does not run elsewhere as it is: it needs the backups, the age key and
the 1Password items behind k8s-ops. These parts may still save you time:

- **Talos on a provider without a Talos image**, through kexec from cloud-init:
  [`terraform/shared/`](terraform/shared/user-data.yaml.tftpl)
- **Flux using another repository as its source**, with patches for a single node without NFS:
  [`kubernetes/base/ks/`](kubernetes/base/ks)
- **A drill next to the live cluster** that cannot write to its backups, send mail or run its
  automations: [`kubernetes/guard/`](kubernetes/guard) and the assertions in
  [`scripts/check.sh`](scripts/check.sh)
- **A Velero restore that checks itself** against the backup, byte by byte:
  [`kubernetes/restore/`](kubernetes/restore)
- **What went wrong the first time:** [docs/drills.md](docs/drills.md)

## License

[WTFPL](LICENSE): do what the fuck you want to. No warranty of any kind; try it on a VM you can
throw away. `bootstrap/helmfile/` comes from
[onedr0p/cluster-template](https://github.com/onedr0p/cluster-template) and stays under its
[MIT license](bootstrap/helmfile/LICENSE).
