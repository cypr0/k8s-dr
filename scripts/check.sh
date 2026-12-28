#!/usr/bin/env bash
# Renders both modes exactly as Flux would, including the Helm charts, checks
# the result against the Kubernetes schemas and asserts the guard rails.
# Needs no cluster and changes nothing.
# shellcheck disable=SC2016 # jq expressions, not shell variables
set -euo pipefail
cd "$(dirname "$0")/.."
src=.cache/k8s-ops
[ -d "${src}" ] || ./scripts/source.sh
out="$(mktemp -d)"
trap 'rm -rf "${out}"' EXIT
mkdir -p .cache/charts
failed=0

ok() { printf '  ok    %s\n' "$1"; }
bad() {
    printf '  FAIL  %s\n' "$1"
    failed=1
}

# Values for ${...}; the real ones only exist encrypted
vars='{"SECRET_DOMAIN": "example.com", "SECRET_SECOND_DOMAIN": "example.org", "S3_ENDPOINT": "https://s3.example.com", "S3_REGION": "region", "DR_ID": "dr-20260101-0000", "DR_MODE": "check"}'

render_kustomization() {
    local mode="$1" file="$2" id path source root
    id="$(jq -r '"\(.metadata.namespace)_\(.metadata.name)"' "${file}")"
    path="$(jq -r .spec.path "${file}")"
    source="$(jq -r .spec.sourceRef.name "${file}")"
    root=.
    [ "${source}" = flux-system ] || root="${src}"
    jq --argjson v "${vars}" 'if .spec.postBuild then .spec.postBuild = {substitute: $v} else . end' "${file}" >"${file}.sub"
    if ! flux build kustomization "$(jq -r .metadata.name "${file}")" -n "$(jq -r .metadata.namespace "${file}")" \
        --path "${root}/${path}" --kustomization-file "${file}.sub" --dry-run --in-memory-build --strict-substitute \
        >"${out}/${mode}/built/${id}.yaml" 2>"${out}/${mode}/built/${id}.err"; then
        printf '  FAIL  %s does not build: %s\n' "${id}" "$(tail -3 "${out}/${mode}/built/${id}.err")"
        return 1
    fi
}

render_chart() {
    local mode="$1" file="$2" name ns url tag repo chart tmp
    name="$(jq -r .hr.metadata.name "${file}")"
    ns="$(jq -r '.hr.metadata.namespace' "${file}")"
    url="$(jq -r '.oci.spec.url // ""' "${file}")"
    tag="$(jq -r '.oci.spec.ref.tag // ""' "${file}")"
    repo="$(jq -r '.repo.spec.url // ""' "${file}")"
    if [ -n "${repo}" ]; then
        url="$(jq -r .hr.spec.chart.spec.chart "${file}")"
        tag="$(jq -r .hr.spec.chart.spec.version "${file}")"
    fi
    [ -n "${url}" ] || {
        echo "  FAIL  ${ns}/${name}: no chart source found"
        return 1
    }
    chart=".cache/charts/$(tr -c 'A-Za-z0-9.\n' '-' <<<"${url}-${tag}")"
    if [ ! -d "${chart}" ]; then
        tmp="$(mktemp -d "${out}/pull.XXXXXX")"
        helm pull "${url}" ${repo:+--repo "${repo}"} --version "${tag}" --untar --untardir "${tmp}" >/dev/null 2>"${tmp}/err" || {
            echo "  FAIL  ${ns}/${name}: $(tail -1 "${tmp}/err")"
            return 1
        }
        mv "${tmp}"/*/ "${chart}" 2>/dev/null || true
    fi
    jq '.hr.spec.values // {}' "${file}" >"${file}.values"
    helm template "$(jq -r '.hr.spec.releaseName // .hr.metadata.name' "${file}")" "${chart}" -n "${ns}" --values "${file}.values" \
        --api-versions monitoring.coreos.com/v1 --api-versions gateway.networking.k8s.io/v1 --api-versions cilium.io/v2 \
        >"${out}/${mode}/charts/${ns}_${name}.yaml" 2>"${file}.err" || {
        echo "  FAIL  ${ns}/${name} does not render: $(tail -2 "${file}.err")"
        return 1
    }
}

# assert MODE DESCRIPTION FILE JQ: the jq expression over all objects must be true
assert() {
    if jq -e "$3" "$1" >/dev/null; then ok "$2"; else bad "$2"; fi
}

for mode in drill emergency; do
    echo "== ${mode}"
    d="${out}/${mode}"
    mkdir -p "${d}/ks" "${d}/built" "${d}/hr" "${d}/charts"
    kustomize build "kubernetes/clusters/${mode}" | yq -o json -I0 | jq -s . >"${d}/entry.json"
    jq -c '.[] | select(.kind == "Kustomization")' "${d}/entry.json" | {
        i=0
        while read -r ks; do
            i=$((i + 1))
            printf '%s\n' "${ks}" >"${d}/ks/${i}.json"
        done
    }
    # shellcheck disable=SC2016
    missing="$(jq -r '[.[] | select(.kind == "Kustomization")] as $k | [$k[] | "\(.metadata.namespace)/\(.metadata.name)"] as $have
        | $k[] | .metadata.name as $n | .spec.dependsOn[]? | "\(.namespace)/\(.name)" as $d
        | select($have | index($d) | not) | "\($n) needs \($d)"' "${d}/entry.json")"
    if [ -z "${missing}" ]; then ok "every dependency exists"; else bad "dependencies: ${missing}"; fi

    pids=()
    for f in "${d}"/ks/*.json; do
        render_kustomization "${mode}" "${f}" &
        pids+=($!)
    done
    good=1
    for p in "${pids[@]}"; do wait "${p}" || good=0; done
    if [ "${good}" = 1 ]; then ok "${#pids[@]} Kustomizations build"; else bad "not all Kustomizations build"; fi
    cat "${d}"/built/*.yaml | yq -o json -I0 | jq -s 'map(select(. != null))' >"${d}/built.json"

    jq -c '. as $a | .[] | select(.kind == "HelmRelease") | . as $h
        | {hr: $h, repo: ([$a[] | select(.kind == "HelmRepository" and .metadata.name == $h.spec.chart.spec.sourceRef.name)] | first), oci: ([$a[] | select(.kind == "OCIRepository" and .metadata.name == $h.spec.chartRef.name
            and .metadata.namespace == ($h.spec.chartRef.namespace // $h.metadata.namespace))] | first)}' "${d}/built.json" | {
        i=0
        while read -r hr; do
            i=$((i + 1))
            printf '%s\n' "${hr}" >"${d}/hr/${i}.json"
        done
    }
    good=1
    n=0
    pids=()
    for f in "${d}"/hr/*.json; do
        n=$((n + 1))
        render_chart "${mode}" "${f}" &
        pids+=($!)
    done
    for p in "${pids[@]}"; do wait "${p}" || good=0; done
    if [ "${good}" = 1 ]; then ok "${n} Helm charts render"; else bad "not all Helm charts render"; fi
    cat "${d}"/charts/*.yaml | yq -o json -I0 | jq -s 'map(select(. != null))' >"${d}/charts.json"
    jq -s 'add' "${d}/entry.json" "${d}/built.json" "${d}/charts.json" >"${d}/all.json"

    if jq -r '.[] | select(.sops == null and .kind != "CustomResourceDefinition") | "---\n" + tojson' "${d}/all.json" |
        kubeconform -strict -ignore-missing-schemas -schema-location default \
            -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
            -cache .cache -summary >"${d}/conform" 2>&1; then
        ok "schemas: $(tail -1 "${d}/conform")"
    else
        bad "schemas: $(grep -v '^Summary' "${d}/conform" 2>/dev/null | head -20)"
    fi

    a="${d}/all.json"
    assert "${a}" "the live Velero backups are read-only" \
        '[.[] | select(.kind == "BackupStorageLocation" and .metadata.name == "default") | .spec.accessMode] == ["ReadOnly"]'
    assert "${a}" "the object store has no retention" \
        '[.[] | select(.kind == "ObjectStore")] | length == 1 and all(.spec.retentionPolicy == null)'
    assert "${a}" "Postgres is recovered from the live backup" \
        '[.[] | select(.kind == "Cluster" and (.apiVersion | startswith("postgresql"))) | .spec.bootstrap.recovery.source] == ["live"]'
    assert "${a}" "nothing changes DNS records" \
        'any(.[]; .kind == "DNSEndpoint" or ((.metadata.name // "") | test("external-dns|cloudflare-dns"))) | not'
    assert "${a}" "no live address is left in the DNS server" \
        '[.[] | select(.kind == "ConfigMap" and .metadata.name == "coredns") | .data.Corefile] | length == 1 and all(test("10\\.43\\.38\\.197") | not)'
    assert "${a}" "the app names lead to this cluster, search domains included" \
        '[.[] | select(.kind == "ConfigMap" and .metadata.name == "coredns") | .data.Corefile]
          | length == 1 and all(contains("rewrite stop name regex ^(id|cloud|collabora|paperless|n8n)\\.example.com\\. envoy-internal.network.svc.cluster.local answer auto"))'
    assert "${a}" "the Dragonfly operator reaches the admin port" \
        'any(.[]; .kind == "CiliumNetworkPolicy" and .metadata.name == "dragonfly"
          and any(.spec.ingress[]; any(.fromEndpoints[]?; .matchLabels["app.kubernetes.io/name"] == "dragonfly-operator") and .toPorts[0].ports[0].port == "9999"))'
    assert "${a}" "no NFS volume of the Proxmox is mounted" \
        'any(.[]; .kind != "CustomResourceDefinition" and (.kind == "PersistentVolume" or any(.. | objects; has("nfs")))) | not'
    assert "${a}" "all volumes fit the local storage class" \
        '[.[] | select(.kind == "PersistentVolumeClaim")] | length > 0 and all(.spec.accessModes == ["ReadWriteOnce"] and .spec.storageClassName == "zfs-nfs")'
    # Left for what is not rendered here: Talos and the control plane, Flux,
    # Postgres, Dragonfly, Envoy
    assert "${a}" "the reservations fit on 4 vCPU and 16 GB" '
        def cpu: tostring | if endswith("m") then .[:-1] | tonumber else tonumber * 1000 end;
        def mem: tostring | if endswith("Gi") then (.[:-2] | tonumber) * 1024 elif endswith("Mi") then .[:-2] | tonumber else 0 end;
        [.[] | select(.kind | IN("Deployment", "StatefulSet", "DaemonSet")) | (.spec.replicas // 1) as $r
          | .spec.template.spec.containers[].resources.requests // {} | {c: ((.cpu // 0 | cpu) * $r), m: ((.memory // "0" | mem) * $r)}]
        | (map(.c) | add) < 2500 and (map(.m) | add) < 11000'
    # A size that differs would block the app later: a claim cannot shrink
    assert "${a}" "restored volumes match the claims of the apps" \
        "$(jq -r '[.[] | .namespace as $n | .volumes[] | "\($n)/\(.claim)=\(.size)"] | tojson' kubernetes/restore/targets.json) - [.[] | select(.kind == \"PersistentVolumeClaim\") | \"\\(.metadata.namespace)/\\(.metadata.name)=\\(.spec.resources.requests.storage)\"] == []"

    if [ "${mode}" = drill ]; then
        assert "${a}" "drill: Postgres archives nothing" \
            '[.[] | select(.kind == "Cluster" and (.apiVersion | startswith("postgresql"))) | .spec.plugins] == [null]'
        assert "${a}" "drill: no backup is scheduled" \
            'any(.[]; .kind == "ScheduledBackup" or .kind == "Schedule") | not'
        assert "${a}" "drill: no Cloudflare tunnel" \
            'any(.[]; any(.. | strings; test("cloudflare/cloudflared"))) | not'
        assert "${a}" "drill: n8n unpublishes every workflow before it starts" \
            '[.[] | select(.kind == "Deployment" and .metadata.name == "n8n") | .spec.template.spec
              | (.initContainers // [] | any(.command == ["n8n", "unpublish:workflow", "--all"] and (.image | endswith(":0.0.0") | not)))] == [true]'
        assert "${a}" "drill: the apps cannot reach the internet" \
            'any(.[]; .kind == "CiliumClusterwideNetworkPolicy" and .metadata.name == "drill-no-internet"
              and .spec.egressDeny == [{"toEntities": ["world"]}]
              and .spec.endpointSelector.matchExpressions[0].values == ["n8n", "nextcloud", "paperless"])'
        assert "${a}" "drill: authentik reaches only the login captcha" \
            '[.[] | select((.kind | startswith("Cilium")) and .metadata.namespace == "security"
                and .spec.endpointSelector.matchLabels["app.kubernetes.io/name"] == "authentik")]
              | map(.metadata.name) == ["authentik-drill"]'
        assert "${a}" "drill: every app waits for the network lock" \
            '[.[] | select(.kind == "Kustomization" and .metadata.namespace == "flux-system"
                and (.metadata.name | IN("authentik", "nextcloud", "paperless", "n8n")))]
              | length == 4 and all(any(.spec.dependsOn[]; .name == "guard"))'
    else
        assert "${a}" "emergency: Postgres archives under a name of its own" \
            '[.[] | select(.kind == "Cluster" and (.apiVersion | startswith("postgresql"))) | .spec.plugins[0].parameters.serverName] == ["dr-20260101-0000"]'
        assert "${a}" "emergency: file backups go to a prefix of their own" \
            '([.[] | select(.kind == "Schedule") | .spec.template.storageLocation] == ["dr"])
              and ([.[] | select(.kind == "BackupStorageLocation" and .metadata.name == "dr") | .spec.objectStorage.prefix] == ["dr-20260101-0000"])'
        assert "${a}" "emergency: the Cloudflare tunnel runs" \
            'any(.[]; .kind == "Deployment" and any(.. | strings; test("cloudflare/cloudflared")))'
    fi
    [ -z "${KEEP:-}" ] || cp "${a}" "${KEEP}/${mode}.json"
done

echo "== bootstrap"
# The bootstrap charts need every value a real run needs
for f in crds.yaml apps.yaml.gotmpl; do
    if DR_MODE=drill DR_REPO_URL=https://example.com/k8s-dr.git helmfile --file "bootstrap/helmfile/${f}" template --quiet >"${out}/boot.yaml" 2>"${out}/boot.err"; then
        ok "${f} renders"
    else
        bad "${f}: $(tail -3 "${out}/boot.err")"
    fi
done
echo "== scripts and infrastructure"
if shellcheck -s bash scripts/*.sh kubernetes/restore/restore.sh; then ok "shellcheck"; else bad "shellcheck"; fi
if tofu fmt -check -recursive terraform >/dev/null; then ok "OpenTofu format"; else bad "OpenTofu format"; fi
for dir in terraform/*/; do
    p="$(basename "${dir}")"
    [ -f "${dir}/op.env" ] || continue
    if (cd "${dir}" && tofu init -backend=false -input=false && tofu validate -no-color) >"${out}/tofu" 2>&1; then
        ok "${p}: OpenTofu"
    else
        bad "${p}: OpenTofu: $(tail -5 "${out}/tofu")"
    fi
done
# Both providers reject or ignore anything that is not cloud-config
# shellcheck disable=SC2016
if [ "$(sed 's/\${base}/x/g' terraform/shared/user-data.yaml.tftpl | tee "${out}/user-data" | head -1)" = "#cloud-config" ] &&
    [ "$(yq '.runcmd[0][0]' "${out}/user-data")" = "$(yq '.write_files[0].path' "${out}/user-data")" ] &&
    yq '.write_files[0].content' "${out}/user-data" | bash -n; then
    ok "first boot script"
else
    bad "first boot script"
fi
# eos: address behind a port forward. Hetzner: public address on the node.
talhelper gensecret >"${out}/secret.yaml" 2>/dev/null
for ips in "172.31.60.2 203.0.113.1" "203.0.113.1 203.0.113.1"; do
    if (cd talos && nodeIP="${ips% *}" publicIP="${ips#* }" installDisk=/dev/sda talhelper genconfig \
        --secret-file "${out}/secret.yaml" --out-dir "${out}/talos" --no-gitignore) >"${out}/talhelper" 2>&1 &&
        talosctl validate --mode metal --config "${out}/talos/k8s-dr-k8s-dr-0.yaml" >>"${out}/talhelper" 2>&1; then
        ok "Talos configuration for node ${ips% *}"
    else
        bad "Talos configuration for node ${ips% *}: $(tail -5 "${out}/talhelper")"
    fi
done

if [ "${failed}" != 0 ]; then
    echo "Checks FAILED"
    exit 1
fi
echo "All checks passed"
