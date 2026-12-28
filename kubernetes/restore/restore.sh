#!/bin/bash
# Restores the files of each app in targets.json from its Velero backup, before
# Flux starts the app.
#
# Velero writes volume data through a pod, so it restores the app's pod. A
# resource modifier turns that pod into a data loader: every container is
# replaced by verify.sh, so no app code runs, and only the volumes of
# targets.json are mounted. The same method restores the backups every week in
# k8s-ops (kubernetes/apps/velero/restore-test).
#
# State lives in the ConfigMap dr-restore-state: an app marked "done" is never
# touched again.
set -euo pipefail

RUN="$(date -u +%Y%m%d-%H%M%S)"
STATE_CM=dr-restore-state
WAIT_BACKUPS=1200
WAIT_RESTORE=14400
WAIT_VERIFY=3600

log() { printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*"; }
die() {
    log "FAILED: $*"
    exit 1
}
now() { date -u +%s; }
kv() { kubectl -n velero "$@"; }

state() { kv get configmap "${STATE_CM}" -o json --ignore-not-found | jq -r --arg k "$1" '.data[$k] // ""'; }
set_state() {
    kv get configmap "${STATE_CM}" >/dev/null 2>&1 || kv create configmap "${STATE_CM}" >/dev/null
    kv patch configmap "${STATE_CM}" --type merge \
        -p "$(jq -n --arg k "$1" --arg v "$2" '{data: {($k): $v}}')" >/dev/null
}

# {backup, pod, volumes: [{volume, bytes}]} of the newest usable backup, or
# nothing. Usable: completed, and it holds every volume we want.
find_backup() {
    local target="$1"
    kv get backups.velero.io -o json >/tmp/backups.json
    kv get podvolumebackups.velero.io -o json >/tmp/pvbs.json
    jq -n --slurpfile b /tmp/backups.json --slurpfile p /tmp/pvbs.json \
        --argjson t "${target}" --arg want "${BACKUP_NAME:-}" '
        ($t.volumes | keys) as $vols
        | [ $b[0].items[]
            | select(.status.phase == "Completed" and ($want == "" or .metadata.name == $want)) ]
        | sort_by(.status.startTimestamp) | reverse
        | [ .[] as $bk
            | [ $p[0].items[]
                | select(.metadata.labels["velero.io/backup-name"] == $bk.metadata.name
                    and .spec.pod.namespace == $t.namespace
                    and (.spec.volume as $v | $vols | index($v))
                    and (.status.snapshotID // "") != "") ]
            | group_by(.spec.pod.name)[]
            | select(([.[].spec.volume] | unique) == $vols)
            | {backup: $bk.metadata.name, pod: .[0].spec.pod.name,
               volumes: [.[] | {volume: .spec.volume, bytes: (.status.progress.totalBytes // 0)}]} ]
        | first // empty'
}

modifiers() {
    local target="$1" found="$2"
    jq -n --argjson t "${target}" --argjson f "${found}" --arg image "${VERIFY_IMAGE}" --rawfile verify /config/verify.sh '
        ("^" + ($f.pod | gsub("\\."; "\\.")) + "$") as $re
        | {groupResource: "pods", resourceNameRegex: $re} as $match
        | {version: "v1", resourceModifierRules: [
            # Keep only the init container Velero adds to wait for the data
            {conditions: $match, patches: [
                {operation: "move", from: "/spec/initContainers/0", path: "/spec/restoreWait"},
                {operation: "replace", path: "/spec/initContainers", value: "[]"},
                {operation: "move", from: "/spec/restoreWait", path: "/spec/initContainers/0"}]},
            {conditions: $match, mergePatches: [{patchData: ({
                metadata: {ownerReferences: null},
                spec: {
                    automountServiceAccountToken: false, serviceAccountName: "default", serviceAccount: null,
                    restartPolicy: "Never", affinity: null, nodeSelector: null, topologySpreadConstraints: null,
                    volumes: [$t.volumes | to_entries[] | {name: .key, persistentVolumeClaim: {claimName: .value.claim}}],
                    containers: [{
                        name: "verify", image: $image, command: ["sh", "-c", $verify],
                        volumeMounts: [$t.volumes | keys[] | {name: ., mountPath: ("/restore/" + .), readOnly: true}],
                        resources: {requests: {cpu: "10m", memory: "16Mi"}, limits: {memory: "256Mi"}},
                        securityContext: {
                            runAsUser: 0, runAsNonRoot: false, allowPrivilegeEscalation: false, readOnlyRootFilesystem: true,
                            capabilities: {drop: ["ALL"], add: ["DAC_READ_SEARCH"]}, seccompProfile: {type: "RuntimeDefault"}}}]}} | tojson)}]}]}'
}

create_claims() {
    local target="$1" ns claim size
    ns="$(jq -r .namespace <<<"${target}")"
    while read -r claim size; do
        if [ -n "$(kubectl -n "${ns}" get pvc "${claim}" -o name --ignore-not-found)" ]; then
            log "  volume ${claim} is left from an interrupted run, reusing it"
            continue
        fi
        jq -n --arg n "${claim}" --arg s "${size}" --arg sc "${STORAGE_CLASS}" '
            {apiVersion: "v1", kind: "PersistentVolumeClaim", metadata: {name: $n},
             spec: {accessModes: ["ReadWriteOnce"], storageClassName: $sc, resources: {requests: {storage: $s}}}}' |
            kubectl -n "${ns}" create -f - >/dev/null
    done < <(jq -r '.volumes[] | "\(.claim) \(.size)"' <<<"${target}")
}

verify() {
    local ns="$1" found="$2" restore="$3" pod deadline msg="" vol want line got bytes links
    pod="$(jq -r .pod <<<"${found}")"
    # Velero reports success per volume; a missing one would go unnoticed
    want="$(jq '.volumes | length' <<<"${found}")"
    got="$(kv get podvolumerestores.velero.io -l "velero.io/restore-name=${restore}" -o json |
        jq '[.items[] | select(.status.phase == "Completed")] | length')"
    [ "${got}" -ge "${want}" ] || die "${ns}: ${got} of ${want} volumes restored"

    deadline=$(($(now) + WAIT_VERIFY))
    until grep -q '^RT-DONE' <<<"${msg}"; do
        [ "$(now)" -lt "${deadline}" ] || die "${ns}: no result from the verifier in pod ${pod}"
        sleep 10
        msg="$(kubectl -n "${ns}" get pod "${pod}" \
            -o jsonpath='{.status.containerStatuses[?(@.name=="verify")].state.terminated.message}')"
    done
    for vol in $(jq -r '.volumes[].volume' <<<"${found}"); do
        want="$(jq -r --arg v "${vol}" '.volumes[] | select(.volume == $v) | .bytes' <<<"${found}")"
        line="$(grep "^RT-VOLUME name=${vol} " <<<"${msg}")" || die "${ns}/${vol}: not checked"
        log "  ${line} (backup: ${want} bytes)"
        bytes="$(sed -n 's/.* bytes=\([0-9]*\).*/\1/p' <<<"${line}")"
        links="$(sed -n 's/.* link_bytes=\([0-9]*\).*/\1/p' <<<"${line}")"
        if [[ "${line}" != *" read_errors=0 walk_errors=0" ]] ||
            [[ "${bytes}" != "${want}" && "$((bytes + links))" != "${want}" ]]; then
            die "${ns}/${vol}: does not match the backup"
        fi
    done
}

restore_app() {
    local target="$1" ns app found="" backup deadline cm restore phase=""
    ns="$(jq -r .namespace <<<"${target}")"
    app="$(jq -r .app <<<"${target}")"
    case "$(state "${ns}")" in
    done*)
        log "${ns}: already restored, nothing to do"
        return
        ;;
    started*) log "${ns}: continuing an interrupted run" ;;
    *)
        # No record of ours, but data is there: someone uses it
        [ -z "$(kubectl -n "${ns}" get pvc -o json | jq -r --argjson t "${target}" \
            '.items[].metadata.name | select(. as $n | [$t.volumes[].claim] | index($n))')" ] ||
            die "${ns}: volumes exist but were not created by this job; refusing to overwrite them"
        ;;
    esac

    log "${ns}: looking for a backup"
    deadline=$(($(now) + WAIT_BACKUPS))
    until [ -n "${found}" ]; do
        # Velero reads the backups one by one. Until it has
        # read them all, the newest one here may not be the newest there is.
        if [ -n "$(kv get backupstoragelocation default -o jsonpath='{.status.lastSyncedTime}')" ]; then
            found="$(find_backup "${target}")"
            [ -n "${found}" ] && break
        fi
        [ "$(now)" -lt "${deadline}" ] || die "${ns}: no completed backup holds all volumes"
        sleep 20
    done
    backup="$(jq -r .backup <<<"${found}")"
    log "${ns}: restoring ${backup}, $(jq '[.volumes[].bytes] | add' <<<"${found}") bytes"

    set_state "${ns}" "started ${RUN}"
    # Pod of an interrupted run
    kubectl -n "${ns}" delete pod "$(jq -r .pod <<<"${found}")" --ignore-not-found --wait=true >/dev/null
    create_claims "${target}"

    cm="dr-modifiers-${ns}"
    modifiers "${target}" "${found}" >/tmp/rules.json
    kv create configmap "${cm}" --from-file=rules.yaml=/tmp/rules.json --dry-run=client -o yaml | kv apply -f - >/dev/null
    restore="dr-${ns}-${RUN}"
    # persistentvolumes must be listed or Velero restores no volume data at all
    jq -n --arg n "${restore}" --arg b "${backup}" --arg ns "${ns}" --arg app "${app}" --arg cm "${cm}" '
        {apiVersion: "velero.io/v1", kind: "Restore", metadata: {name: $n, namespace: "velero"},
         spec: {backupName: $b, includedNamespaces: [$ns],
                includedResources: ["pods", "persistentvolumeclaims", "persistentvolumes"],
                labelSelector: {matchLabels: {"app.kubernetes.io/name": $app}},
                itemOperationTimeout: "8h", resourceModifier: {kind: "ConfigMap", name: $cm}}}' |
        kubectl create -f - >/dev/null

    deadline=$(($(now) + WAIT_RESTORE))
    while :; do
        phase="$(kv get restores.velero.io "${restore}" -o jsonpath='{.status.phase}')"
        case "${phase}" in
        Completed) break ;;
        PartiallyFailed | Failed | FailedValidation) die "${ns}: restore ${restore} ended ${phase}" ;;
        esac
        [ "$(now)" -lt "${deadline}" ] || die "${ns}: restore ${restore} still ${phase:-new}"
        sleep 10
    done

    verify "${ns}" "${found}" "${restore}"
    kubectl -n "${ns}" delete pod -l "velero.io/restore-name=${restore}" --wait=true >/dev/null
    set_state "${ns}" "done ${backup}"
    log "${ns}: done"
}

while read -r target; do
    restore_app "${target}"
done < <(jq -c '.[]' /config/targets.json)
log "All files restored"
