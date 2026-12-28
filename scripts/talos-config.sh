#!/usr/bin/env bash
# Writes the Talos configuration: scripts/talos-config.sh <secrets file> <output directory>
# Needs nodeIP, publicIP and installDisk, which come from OpenTofu (scripts/talos.sh).
set -euo pipefail
cd "$(dirname "$0")/../talos"
umask 077
: "${nodeIP:?}" "${publicIP:?}" "${installDisk:?}"
version() { sed -nE "s/^$1: (.+)$/\1/p" versions.yaml; }
talosctl gen config k8s-dr "https://${nodeIP}:6443" \
    --force --with-docs=false --with-examples=false \
    --with-secrets "$1" --output "$2" --output-types controlplane,talosconfig \
    --talos-version "$(version talosVersion)" \
    --kubernetes-version "$(version kubernetesVersion)" \
    --install-disk "${installDisk}" \
    --install-image "factory.talos.dev/metal-installer/$(version schematic):$(version talosVersion)" \
    --additional-sans "127.0.0.1,${publicIP}" \
    --config-patch @patches/machine.yaml \
    --config-patch @patches/cluster.yaml
