# AWS Disaster Recovery & Backup Automation

An Infrastructure as Code reference for creating encrypted, tag-driven AWS Backup coverage for EC2 and EBS workloads. It is designed as a starting point for a recovery-ready account, not as a claim of a production deployment.

## What it provisions

- An AWS Backup vault encrypted with a customer-managed KMS key
- A daily backup plan with 35-day retention
- A selection that protects resources tagged `backup = daily`
- A scoped IAM role used by AWS Backup

## Local validation

```bash
terraform -chdir=terraform init -backend=false
terraform -chdir=terraform fmt -check
terraform -chdir=terraform validate
terraform -chdir=terraform test
bash scripts/verify-restore.sh
```

The test uses a mocked AWS provider. The restore drill starts two disposable local PostgreSQL containers, dumps synthetic rows, restores to the independent target and compares row count and a content digest. It cleans up its own containers and volumes.

Verified 29 November 2026: Terraform validation and one mocked test passed; the local backup/restore drill restored both synthetic rows and matched their content digest. No AWS resources were provisioned. Local restore timing is not an AWS RTO or RPO measurement.

## Kubernetes resource recovery with Velero

With Docker, Kind, kubectl and Velero CLI 1.19.0 installed:

```bash
kind create cluster --name recovery-lab --image kindest/node:v1.34.3 --kubeconfig ./recovery-lab.kubeconfig
bash scripts/verify-velero.sh ./recovery-lab.kubeconfig
kind delete cluster --name recovery-lab --kubeconfig ./recovery-lab.kubeconfig
```

The script rejects non-loopback or non-Kind contexts and existing lab namespaces. It starts a cluster-internal MinIO store using digest-pinned evaluation images, generates ephemeral local-only credentials, installs Velero 1.19.0 and AWS-compatible object-store plugin 1.15.0, then backs up a synthetic namespace with snapshots disabled. It restores into a separate namespace and verifies the ConfigMap and real HTTP response. The AWS plugin talks only to MinIO, not AWS S3. Delete the disposable cluster after testing; the local store is intentionally ephemeral.

Verified 29 November 2026: Velero Backup and Restore both reached `Completed`, the restored Deployment became Ready, and the original synthetic content matched over HTTP. The MinIO evaluation pattern is based on the [Velero local evaluation guide](https://velero.io/docs/v1.19/contributions/minio/).

The same script now installs the Velero node agent and runs a separate file-system backup drill. A PVC uses the Kind local-path provisioner's `local` volume type (rather than unsupported `hostPath`), and the pod explicitly opts in its data volume. The source receives two synthetic ledger lines; Velero restores them into a distinct namespace and newly provisioned PV. Verified 29 November 2026: the backup, PodVolumeBackup and restore all reached `Completed`, the restored pod became Ready, and its file SHA-256 exactly matched the original on a distinct PV. The lab verifies a quiescent synthetic file only, not live database consistency, cross-cluster recovery, production MinIO durability or cloud snapshots. See [Velero file-system backup](https://velero.io/docs/v1.19/file-system-backup/).

## Deployment boundary

An actual AWS deployment is intentionally outside this local lab. It creates billable resources and requires separate approval, account-specific review and a recovery exercise.

## Recovery runbook

1. Select a recovery point in AWS Backup.
2. Restore to an isolated recovery environment.
3. Validate application health and data integrity.
4. Record recovery time and outcome in the incident log.

## Security

Do not commit Terraform state, credentials, or recovery-point identifiers. The provided `.gitignore` excludes local state files.
## MongoDB logical recovery drill

```bash
bash mongo-recovery/verify.sh
```

The script creates independent MongoDB 8.0.38 source/restore containers with generated credentials and distinct volumes, writes two synthetic records with a unique order index and validator, and streams a gzip `mongodump` archive into a private temporary file. It hashes the archive, restores via `mongorestore` to the independent target, and compares sorted content, record count, index and active schema validation.

Verified 30 November 2026: two documents restored with zero failures, archive SHA-256 remained identical, the unique index and validator were preserved, and invalid data was still rejected. The containers, volumes and temporary archive are removed. This is a logical backup of quiescent educational data, not an Atlas backup, ongoing-write consistency, production RTO/RPO or encrypted off-site storage proof.
