#!/usr/bin/env bash
# Installs the network and Flux on an empty cluster. Flux does the rest.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="$1"
url="$2"
src=.cache/k8s-ops
log() { gum log -t rfc3339 -s -l info "$@"; }

[ -f "${SOPS_AGE_KEY_FILE}" ] || {
    echo "No age key at ${SOPS_AGE_KEY_FILE}. Copy it there or set SOPS_AGE_KEY_FILE." >&2
    exit 1
}
[ -d "${src}" ] || ./scripts/source.sh

log "Namespaces"
for ns in flux-system database velero; do
    kubectl create namespace "${ns}" --dry-run=client -o yaml | kubectl apply --server-side -f - >/dev/null
done

log "Secrets"
for f in "${src}/bootstrap/sops-age.sops.yaml" "${src}/kubernetes/components/sops/cluster-secrets.sops.yaml"; do
    sops decrypt "${f}" | kubectl -n flux-system apply --server-side -f - >/dev/null
done

# DR_ID names the backups an emergency cluster writes. It must be new for each
# cluster: Postgres refuses to archive into a name that is already in use.
id="$(kubectl -n flux-system get configmap dr-settings -o jsonpath='{.data.DR_ID}' 2>/dev/null || true)"
id="${id:-dr-$(date -u +%Y%m%d-%H%M)}"
for ns in flux-system database velero; do
    kubectl -n "${ns}" create configmap dr-settings --from-literal=DR_ID="${id}" --from-literal=DR_MODE="${mode}" \
        --dry-run=client -o yaml | kubectl apply --server-side -f - >/dev/null
done

export DR_MODE="${mode}" DR_REPO_URL="${url}"
log "CRDs"
helmfile --file bootstrap/helmfile/crds.yaml template --quiet |
    yq eval-all --exit-status 'select(.kind == "CustomResourceDefinition")' |
    kubectl apply --server-side --force-conflicts -f - >/dev/null
log "Network and Flux"
helmfile --file bootstrap/helmfile/apps.yaml.gotmpl sync --hide-notes
log "Flux is running, follow it with: just status" mode "${mode}" id "${id}"
