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
for ns in velero velero-source velero-restored; do if k get namespace "$ns" >/dev/null 2>&1; then echo "Namespace already exists: $ns" >&2; exit 2; fi; done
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
v install --image velero/velero:v1.19.0 --provider aws --plugins velero/velero-plugin-for-aws:v1.15.0 --bucket velero --secret-file "$credentials" --use-volume-snapshots=false --backup-location-config region=minio,s3ForcePathStyle=true,s3Url=http://minio.velero.svc:9000 --wait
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
