#!/usr/bin/env bash
# Runs OpenTofu for one provider: scripts/tofu.sh <eos|hetzner> <arguments>
# Credentials come from 1Password (op.env) unless they are already exported.
set -euo pipefail
cd "$(dirname "$0")/../terraform"
provider="$1"
shift
[ -f "${provider}/op.env" ] || {
    echo "Unknown provider '${provider}'. Available: $(printf '%s ' */op.env | sed 's#/op.env##g')" >&2
    exit 1
}
run=(tofu)
while read -r name; do
    [ -n "${!name:-}" ] || run=(op run --env-file=op.env -- tofu)
done < <(sed -nE 's/^([A-Z_]+)=.*/\1/p' "${provider}/op.env")
cd "${provider}"
exec "${run[@]}" "$@"
