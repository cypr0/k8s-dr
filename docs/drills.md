# Drills

## 2026-12-28, third run, Hetzner Cloud (CPX42, Helsinki), Talos 1.15.0

First run on Talos 1.15.0, with the configuration written by `talosctl` instead of talhelper. No intervention.

| Step | Finished after |
|---|---|
| VM created | 0:41 |
| Kubernetes answers | 3:24 |
| Flux runs | 5:33 |
| Postgres recovered, all databases | 14:20 |
| Authentik and n8n | 16:20 |
| Files restored | 16:45 |
| Nextcloud | 18:02 |
| Paperless, everything ready | 18:36 |

Same result as the second run: valid certificates, files identical to the backup, row counts equal to the
live ones, drill lock intact.

## 2026-12-28, second run, Hetzner Cloud (CPX42, Helsinki)

The three commands from the runbook, on a new VM, without any intervention.

| Step | Finished after |
|---|---|
| VM created | 0:23 |
| Kubernetes answers | 2:43 |
| Flux runs | 5:14 |
| Postgres recovered, all databases | 14:27 |
| Authentik and n8n | 16:17 |
| Files restored | 17:00 |
| Nextcloud | 18:08 |
| Paperless, everything ready | 18:42 |

None of the problems of the first run came back. All apps answered with valid certificates, all files matched
that day's backup to the byte, and the row counts of the four databases equalled the live ones. The drill
lock held: n8n workflows off, no internet, Velero read-only, no tunnel. Three Paperless documents added
after the nightly backup had no file, as expected.

eos was tried at the same time and refused to create VMs in both zones.

## 2026-12-28, Hetzner Cloud (CPX42, Helsinki)

eos was the first choice, but created no VMs that day.

| Step | Finished after |
|---|---|
| VM created | 1 min |
| Kubernetes answers | 3 min |
| Flux runs | 10 min (5 of them lost to a hanging Helm wait) |
| Postgres recovered, all databases | 18 min |
| Files restored | 29 min (a second pass was needed) |
| All apps answer | 31 min |

**Data.** The databases were at most a few minutes behind the live ones. The files matched their backup
to the byte: Nextcloud 4.2 GB in 43852 files, Paperless 1.7 GB in 3477 files.

**The gap to know about.** Databases come back to the last minutes, files only to the last nightly
backup (02:00 UTC). Whatever was added in between has a database entry but no file. In Paperless,
`python3 manage.py document_sanity_checker` in the pod lists these documents.

**Found and fixed**

- Bootstrap: Helm waited for hubble-relay, which needs CoreDNS, which waited for Helm.
- Restore: picked yesterday's backup, because Velero had not read the whole list yet.
- Restore: the byte check failed on symlinks, which Kopia counts in some backups only.
- Dragonfly: got no master, since its operator could not reach the admin port. The live cluster has a
  leftover NetworkPolicy that allows it; k8s-ops itself does not.
- DNS: pods resolved the app names to the public address, that is to the live cluster. The network lock
  of the drill stopped them. Only a request from inside a pod shows this.
- Drill lock: also blocked the login captcha.
- Collabora: documents hung while loading. Nextcloud reads Collabora's description once at first start, and
  that failed because of the DNS problem. `php occ richdocuments:activate-config` repeats the step.
  Nextcloud now also waits for Collabora.

**Confirmed**

- By hand in the browser: signing in to Nextcloud, opening a spreadsheet in Collabora,
  Paperless, and n8n with all workflows present and off.
- All n8n workflows were off and none ran. Internet, mail and Pushover were out of reach.
- Nothing was written to the live backups: no WAL of the drill's timeline in the archive, Velero location
  read-only, no backup deleted.
- 16 GB are enough: 10 GB used, 84 % reserved.

**Not covered:** `emergency` mode, eos.

The VM was deleted after one hour; nothing was left in the Hetzner project.
