# Security policy

Please do not report vulnerabilities in public issues.

Use [private vulnerability reporting](https://github.com/cypr0/k8s-dr/security/advisories/new)
instead. I aim to acknowledge a report within a week. This is a personal project, so there is no
bounty and no service level. Only the current `main` branch is maintained.

This repository holds no secrets, but a restore handles real ones and real data on a rented VM.
These reports are the most welcome:

- secrets or personal data in this repository, its history or its workflow logs
- a way for a drill to write to the live backups, reach the internet or run automations
- the Talos or Kubernetes API, or an app, reachable by others than the admin addresses
- a restore that reports success although data is missing or altered

For the live cluster and its manifests, see the
[policy of k8s-ops](https://github.com/cypr0/k8s-ops/security/policy). For flaws in the software
that is deployed, please go to that project.
