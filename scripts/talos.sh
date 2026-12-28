#!/usr/bin/env bash
# Installs Talos on the VM of the last `just infra-up` and starts Kubernetes.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
run="${PWD}/.run"
log() { gum log -t rfc3339 -s -l info "$@"; }
# until_ok SECONDS WHAT COMMAND...: repeats a command that may hang or fail
until_ok() {
    local end=$((SECONDS + $1)) what="$2" pid
    shift 2
    while :; do
        "$@" >/dev/null 2>&1 &
        pid=$!
        for _ in $(seq 1 20); do
            kill -0 "${pid}" 2>/dev/null || break
            sleep 1
        done
        kill "${pid}" 2>/dev/null || true
        wait "${pid}" 2>/dev/null && return
        [ "${SECONDS}" -lt "${end}" ] || {
            echo "Gave up waiting: ${what}" >&2
            exit 1
        }
        sleep 3
    done
}

provider="$(cat "${run}/provider")"
output() { (cd "terraform/${provider}" && tofu output -raw "$1"); }
publicIP="$(output public_ip)"
nodeIP="$(output node_ip)"
installDisk="$(output install_disk)"
export publicIP nodeIP installDisk TALOSCONFIG="${run}/talosconfig" KUBECONFIG="${run}/kubeconfig"

mkdir -p "${run}/talos"
[ -f "${run}/talsecret.yaml" ] || talhelper gensecret >"${run}/talsecret.yaml"
(cd talos && talhelper genconfig --secret-file "${run}/talsecret.yaml" --out-dir "${run}/talos" --no-gitignore)
cp "${run}/talos/talosconfig" "${TALOSCONFIG}"
talosctl config endpoint "${publicIP}"
talosctl config node "${nodeIP}"

log "Waiting for Talos in maintenance mode" provider "${provider}" address "${publicIP}"
until_ok 900 "Talos does not answer, see docs/runbook.md" \
    talosctl -n "${publicIP}" -e "${publicIP}" get disks --insecure
talosctl -n "${publicIP}" -e "${publicIP}" apply-config --insecure --file "${run}/talos/k8s-dr-k8s-dr-0.yaml"
log "Installing, then starting etcd"
until_ok 900 "etcd bootstrap" talosctl bootstrap
until_ok 300 "kubeconfig" talosctl kubeconfig "${KUBECONFIG}" --force
kubectl config set-cluster k8s-dr --server "https://${publicIP}:6443" >/dev/null
until_ok 600 "Kubernetes API" kubectl get nodes
kubectl get nodes
