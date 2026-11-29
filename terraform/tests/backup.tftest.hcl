mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":{\"Service\":\"backup.amazonaws.com\"},\"Action\":\"sts:AssumeRole\"}]}"
    }
  }
}

run "backup_configuration" {
  command = plan
  assert {
    condition     = aws_kms_key.backup.enable_key_rotation && one(one(aws_backup_plan.daily.rule).lifecycle).delete_after == 35
    error_message = "Expected rotating KMS key and 35 day retention."
  }
  assert {
    condition     = one(aws_backup_selection.daily.selection_tag).key == "backup" && one(aws_backup_selection.daily.selection_tag).value == "daily"
    error_message = "Expected tag-driven backup selection."
  }
}
