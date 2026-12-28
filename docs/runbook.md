# Runbook

## Keep these outside the Proxmox host

Without them no restore is possible, so check once that they all work from another computer:

- the **age key** of k8s-ops (`age.key`); it decrypts the secrets, among them the access to 1Password
- **1Password** with the items `eos-k8s-dr` and `hcloud-k8s-dr`, and the logins of both providers
- access to **GitHub** (this repository and k8s-ops)

The backups are at Intercolo. Their credentials come from 1Password during the restore.

## Preparation

```bash
mise trust && mise install
```

Put the age key at `./age.key` (ignored by git) or point `SOPS_AGE_KEY_FILE` to it. Then name your
own public address, the only one allowed to reach the cluster's APIs, in `terraform/admin.tfvars`:

```hcl
admin_cidrs = ["203.0.113.7/32"]
```

The provider credentials come from 1Password through the `op` CLI. Without 1Password, export the
variables instead.

| Provider | 1Password item (vault `Private`) | Variables | Notes |
|---|---|---|---|
| `eos` | `eos-k8s-dr` | `EOS_CLIENT_ID`, `EOS_CLIENT_SECRET` | may only manage VMs and networks, expires 2027-12-28 |
| `hetzner` | `hcloud-k8s-dr`, field `credential` | `HCLOUD_TOKEN` | read and write token of a Hetzner Cloud project used for nothing else |

## Restore

```bash
just source
```

```bash
just check
```

`<provider>` is `eos` or `hetzner`:

```bash
just infra-up <provider>
```

```bash
just talos
```

```bash
just bootstrap drill
```

or, with the live cluster down for good, `just bootstrap emergency`. Follow it with:

```bash
just status
```

Flux works in this order: platform, Postgres recovery and file restore side by side, Authentik, then
Nextcloud, Paperless and n8n. Write down when each turns ready; the total is your recovery time.

## Look at the result (drill)

`just forward` in one terminal, `just browser` in another. The browser uses a profile of its own, in
which the hostnames lead to the drill cluster. Your normal browser still shows the live one, so check
which window you are in.

- Nextcloud: sign in, open a recent file, open a document in Collabora
- Paperless: search for a recent document and open the PDF
- n8n: workflows and credentials are there, all workflows are inactive
- `just status`: the restore log shows one `RT-VOLUME` line per volume with equal byte counts

## After a drill

```bash
just infra-down <provider>
```

This also deletes the disk. Remove `.run/` for a clean next run. A server
that is only switched off still costs money.

## Emergency: what else to do

- Point nothing in DNS: the records already name the Cloudflare tunnel, which now runs here.
- Hostnames of services that are not restored answer with an error.
- Mail (Mailu) is **not** part of this. Apps cannot send mail until it is restored elsewhere.
- LAN-only names (Paperless, n8n) have no resolver outside the old network; use `just forward` and
  `just browser`.
- The scanner inbox of Paperless and the n8n Assistant's sandbox lived on the Proxmox and are off.
- This cluster backs up daily under its own id, see
  `kubectl -n velero get configmap dr-settings -o yaml`. The way back to a new Proxmox restores
  from there, not from the old backups.

## What a drill does touch outside its cluster

- cert-manager requests a real certificate. For a moment that creates `_acme-challenge` TXT records
  at Cloudflare. Let's Encrypt issues five identical certificates per week; more rebuilds than that
  have to wait.
- The backups are protected by configuration: Velero reads only, Postgres archives nothing. The S3
  key itself may write. A read-only key would be the stronger protection.
- 1Password is only read.

## When something is stuck

| Symptom | Look at |
|---|---|
| eos: "VM creation is currently unavailable" | eos is out of capacity: `just infra-down eos`, `just infra-up hetzner` |
| Hetzner: server type unavailable | set `server_type` (16 GB, not `cax`) or `location` in `terraform/hetzner/terraform.tfvars` |
| VM never reaches Talos | web console of the provider; run `/root/talos.sh` as root |
| `cloudnative-pg-cluster` stays unready | `kubectl -n database logs -l cnpg.io/cluster=postgres --all-containers --tail=50` |
| `restore-files` failed | `kubectl -n velero logs job/dr-restore`, fix the cause, `just restore-again` |
| a Flux Kustomization fails to build | k8s-ops changed; run `just source`, `just check` |
| k8s-ops `main` is broken | pin a working commit in `kubernetes/base/source.yaml`, push |
