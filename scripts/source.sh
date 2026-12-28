#!/usr/bin/env bash
# Checks out k8s-ops into .cache/k8s-ops for the bootstrap and for check.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
ref="${1:-main}"
dir=.cache/k8s-ops
[ -d "${dir}/.git" ] || git clone -q --filter=blob:none --no-checkout https://github.com/cypr0/k8s-ops.git "${dir}"
git -C "${dir}" fetch -q origin "${ref}"
git -C "${dir}" checkout -q --detach FETCH_HEAD
echo "k8s-ops at $(git -C "${dir}" log -1 --format='%h %cs %s')"
