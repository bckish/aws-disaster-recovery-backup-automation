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

## Deployment boundary

An actual AWS deployment is intentionally outside this local lab. It creates billable resources and requires separate approval, account-specific review and a recovery exercise.

## Recovery runbook

1. Select a recovery point in AWS Backup.
2. Restore to an isolated recovery environment.
3. Validate application health and data integrity.
4. Record recovery time and outcome in the incident log.

## Security

Do not commit Terraform state, credentials, or recovery-point identifiers. The provided `.gitignore` excludes local state files.
