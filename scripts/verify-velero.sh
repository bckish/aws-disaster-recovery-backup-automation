#!/usr/bin/env bash
set -euo pipefail
[[ $# == 1 ]] || { echo 'Usage: bash scripts/verify-velero.sh LOCAL_KIND_KUBECONFIG' >&2; exit 2; }
cfg=$1
context=$(kubectl --kubeconfig "$cfg" config current-context)
server=$(kubectl --kubeconfig "$cfg" config view --minify -o jsonpath='{.clusters[0].cluster.server}')
[[ $context == kind-* && $server == https://127.0.0.1:* ]] || { echo 'Use disposable local Kind only' >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
k(){ kubectl --kubeconfig "$cfg" "$@"; }
v(){ velero --kubeconfig "$cfg" "$@"; }
for ns in velero velero-source velero-restored velero-volume-source velero-volume-restored; do if k get namespace "$ns" >/dev/null 2>&1; then echo "Namespace already exists: $ns" >&2; exit 2; fi; done
credentials=$(mktemp)
chmod 600 "$credentials"
trap 'rm -f "$credentials"' EXIT
password=$(openssl rand -hex 24)
printf '[default]\naws_access_key_id = local-lab\naws_secret_access_key = %s\n' "$password" > "$credentials"
k create namespace velero
k -n velero create secret generic local-store --from-literal=username=local-lab --from-literal=password="$password" >/dev/null
k apply -f "$root/kubernetes/minio.yaml"
k -n velero rollout status deployment/minio --timeout=180s
k -n velero wait --for=condition=Complete job/bucket-init --timeout=180s
v install --image velero/velero:v1.19.0 --provider aws --plugins velero/velero-plugin-for-aws:v1.15.0 --bucket velero --secret-file "$credentials" --use-volume-snapshots=false --use-node-agent --backup-location-config region=minio,s3ForcePathStyle=true,s3Url=http://minio.velero.svc:9000 --wait
k -n velero wait --for=jsonpath='{.status.phase}'=Available backupstoragelocations/default --timeout=180s
k create namespace velero-source
k -n velero-source apply -f "$root/kubernetes/demo.yaml"
k -n velero-source rollout status deployment/demo --timeout=180s
v backup create synthetic-demo --include-namespaces velero-source --include-cluster-resources=false --snapshot-volumes=false --wait
test "$(k -n velero get backup synthetic-demo -o jsonpath='{.status.phase}')" = Completed
v restore create synthetic-restore --from-backup synthetic-demo --namespace-mappings velero-source:velero-restored --wait
test "$(k -n velero get restore synthetic-restore -o jsonpath='{.status.phase}')" = Completed
k -n velero-restored rollout status deployment/demo --timeout=180s
test "$(k -n velero-restored get configmap synthetic-payload -o jsonpath='{.data.index\.html}')" = recovery-verified-v1
test "$(k -n velero-restored exec deployment/demo -- wget -qO- http://127.0.0.1/)" = recovery-verified-v1
echo 'PASS: Velero backup and restore completed; restored Kubernetes workload and HTTP content matched'
k -n velero rollout status daemonset/node-agent --timeout=180s
k create namespace velero-volume-source
k -n velero-volume-source apply -f "$root/kubernetes/volume-demo.yaml"
k -n velero-volume-source wait --for=condition=Ready pod/volume-demo --timeout=180s
source_pv=$(k -n velero-volume-source get pvc synthetic-data -o jsonpath='{.spec.volumeName}')
test -n "$(k get pv "$source_pv" -o jsonpath='{.spec.local.path}')"
k -n velero-volume-source exec volume-demo -- sh -c 'printf "synthetic-ledger-row-001\nsynthetic-ledger-row-002\n" > /data/sample.txt'
original=$(k -n velero-volume-source exec volume-demo -- sha256sum /data/sample.txt)
v backup create synthetic-volume --include-namespaces velero-volume-source --include-cluster-resources=false --snapshot-volumes=false --wait
test "$(k -n velero get backup synthetic-volume -o jsonpath='{.status.phase}')" = Completed
test "$(k -n velero get podvolumebackups -l velero.io/backup-name=synthetic-volume -o jsonpath='{.items[0].status.phase}')" = Completed
v restore create synthetic-volume-restore --from-backup synthetic-volume --namespace-mappings velero-volume-source:velero-volume-restored --wait
test "$(k -n velero get restore synthetic-volume-restore -o jsonpath='{.status.phase}')" = Completed
k -n velero-volume-restored wait --for=condition=Ready pod/volume-demo --timeout=180s
restored_pv=$(k -n velero-volume-restored get pvc synthetic-data -o jsonpath='{.spec.volumeName}')
test -n "$restored_pv" && test "$source_pv" != "$restored_pv"
test "$(k -n velero-volume-restored exec volume-demo -- sha256sum /data/sample.txt)" = "$original"
echo 'PASS: Velero file-system backup restored the synthetic file onto a distinct PVC/PV with matching SHA-256'
