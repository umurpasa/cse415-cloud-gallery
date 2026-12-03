# Read by infra/azure through terraform_remote_state.
output "bucket_name" {
  value = aws_s3_bucket.photos.bucket
}

output "region" {
  value = var.region
}

output "lambda_name" {
  value = aws_lambda_function.thumbnail.function_name
}

output "presigner_access_key_id" {
  value     = aws_iam_access_key.presigner.id
  sensitive = true
}

output "presigner_secret_access_key" {
  value     = aws_iam_access_key.presigner.secret
  sensitive = true
}

output "callback_secret" {
  value     = random_password.callback.result
  sensitive = true
}
