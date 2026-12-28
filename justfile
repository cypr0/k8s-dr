set quiet
set shell := ['bash', '-euo', 'pipefail', '-c']
set script-interpreter := ['bash', '-euo', 'pipefail']

run := justfile_dir() / '.run'
source := justfile_dir() / '.cache/k8s-ops'
node_ip := `yq .nodeIP talos/talenv.yaml`
tofu := if env('EOS_CLIENT_SECRET', '') == '' { 'op run --env-file=eos.env -- tofu' } else { 'tofu' }
repo_url := env('DR_REPO_URL', 'https://github.com/cypr0/k8s-dr.git')

# The age key that decrypts the secrets in k8s-ops
export SOPS_AGE_KEY_FILE := env('SOPS_AGE_KEY_FILE', justfile_dir() / 'age.key')
export KUBECONFIG := run / 'kubeconfig'
export TALOSCONFIG := run / 'talosconfig'

[private]
default:
    just -l

[doc('Fetch the k8s-ops manifests the restore builds on')]
source ref='main':
    ./scripts/source.sh "{{ ref }}"

[doc('Render both modes and check the guard rails; needs no cluster')]
check:
    ./scripts/check.sh

[doc('Show what `infra-up` would create')]
infra-plan:
    cd terraform && tofu init && {{ tofu }} plan

[doc('Create network, firewall and VM on eos')]
infra-up:
    cd terraform && tofu init && {{ tofu }} apply

[confirm('Delete the VM, its disk and the network on eos? Data created there is lost. [y/N]')]
[doc('Delete everything `infra-up` created')]
infra-down:
    cd terraform && {{ tofu }} destroy

[doc('Install Talos on the VM and start Kubernetes')]
[script]
talos public_ip:
    umask 077
    mkdir -p "{{ run }}/talos"
    cd talos
    [ -f "{{ run }}/talsecret.yaml" ] || talhelper gensecret > "{{ run }}/talsecret.yaml"
    publicIP="{{ public_ip }}" talhelper genconfig --secret-file "{{ run }}/talsecret.yaml" --out-dir "{{ run }}/talos" --no-gitignore
    cp "{{ run }}/talos/talosconfig" "{{ run }}/talosconfig"
    talosctl config endpoint "{{ public_ip }}"
    talosctl config node "{{ node_ip }}"
    gum log -s -l info "Waiting for Talos in maintenance mode"
    until talosctl -n "{{ public_ip }}" -e "{{ public_ip }}" get disks --insecure &>/dev/null; do sleep 5; done
    talosctl -n "{{ public_ip }}" -e "{{ public_ip }}" apply-config --insecure \
        --file "{{ run }}/talos/k8s-dr-k8s-dr-0.yaml"
    gum log -s -l info "Installing, then starting etcd"
    until talosctl bootstrap &>/dev/null; do sleep 5; done
    until talosctl kubeconfig "{{ run }}/kubeconfig" --force &>/dev/null; do sleep 5; done
    kubectl config set-cluster k8s-dr --server "https://{{ public_ip }}:6443" >/dev/null
    until kubectl get nodes &>/dev/null; do sleep 5; done
    kubectl get nodes

[doc('Start the restore: mode is "drill" or "emergency"')]
[script]
bootstrap mode:
    case "{{ mode }}" in
    drill) ;;
    emergency)
        echo "Emergency mode takes over the public hostnames and runs all n8n workflows."
        echo "It must not run while the live cluster is up."
        gum confirm --default=false "Is the live cluster down, and will it stay down?"
        ;;
    *) gum log -s -l fatal "Unknown mode, use drill or emergency" ;;
    esac
    # A second bootstrap in the other mode would keep half of the first one
    [ "$(kubectl config current-context)" = admin@k8s-dr ] || gum log -s -l fatal "Not the k8s-dr cluster"
    previous="$(kubectl -n flux-system get configmap dr-settings -o jsonpath='{.data.DR_MODE}' 2>/dev/null || true)"
    [ -z "${previous}" ] || [ "${previous}" = "{{ mode }}" ] ||
        gum log -s -l fatal "This cluster was started as ${previous}; build a new one instead"
    ./scripts/bootstrap.sh "{{ mode }}" "{{ repo_url }}"

[doc('Show how far the restore is')]
status:
    kubectl get kustomizations.kustomize.toolkit.fluxcd.io -A
    kubectl -n database get clusters.postgresql.cnpg.io 2>/dev/null || true
    kubectl -n velero logs job/dr-restore --tail=20 2>/dev/null || true

[confirm('Run the file restore again? Apps already restored are skipped. [y/N]')]
[doc('Start the file restore again after it failed')]
restore-again:
    kubectl -n velero delete job dr-restore --ignore-not-found
    flux reconcile kustomization restore-files -n velero --with-source

[doc('Forward the gateway to 127.0.0.1:8443 (see `just browser`)')]
forward:
    kubectl -n network port-forward service/envoy-internal 8443:443

[doc('Open a separate Chrome profile that sends the apps to the forwarded port')]
[script]
browser:
    domain="$(kubectl -n flux-system get secret cluster-secrets -o jsonpath='{.data.SECRET_DOMAIN}' | base64 -d)"
    open -na "Google Chrome" --args --user-data-dir="{{ run }}/chrome" --no-first-run \
        --host-resolver-rules="MAP *.${domain} 127.0.0.1:8443" "https://cloud.${domain}"
