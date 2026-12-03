terraform {
  required_version = ">= 1.10"
  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 5.80" }
    random  = { source = "hashicorp/random", version = "~> 3.6" }
    archive = { source = "hashicorp/archive", version = "~> 2.7" }
  }
  # bucket / region passed with -backend-config in the workflow
  backend "s3" {
    key          = "gallery/aws.tfstate"
    use_lockfile = true
    encrypt      = true
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { project = "cse415-gallery", managed_by = "terraform" }
  }
}

data "aws_caller_identity" "current" {}

locals {
  bucket_name  = "cse415-gallery-photos-${data.aws_caller_identity.current.account_id}"
  callback_url = "https://${var.api_app_name}.azurewebsites.net/api/callback/thumbnail"
}

# ---------- Object storage (private) ----------
resource "aws_s3_bucket" "photos" {
  bucket        = local.bucket_name
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "photos" {
  bucket                  = aws_s3_bucket.photos.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "photos" {
  bucket = aws_s3_bucket.photos.id
  rule { object_ownership = "BucketOwnerEnforced" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "photos" {
  bucket = aws_s3_bucket.photos.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

# Browser uploads directly with a presigned PUT URL. The URL itself is the
# authorization, so any origin may use it.
resource "aws_s3_bucket_cors_configuration" "photos" {
  bucket = aws_s3_bucket.photos.id
  cors_rule {
    allowed_methods = ["PUT", "GET"]
    allowed_origins = ["*"]
    allowed_headers = ["*"]
    max_age_seconds = 3000
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "photos" {
  bucket = aws_s3_bucket.photos.id
  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 1 }
  }
}

# ---------- Shared secret for the Lambda -> Azure callback ----------
resource "random_password" "callback" {
  length  = 48
  special = false
}

resource "aws_secretsmanager_secret" "callback" {
  name                    = "cse415-gallery/callback-secret"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "callback" {
  secret_id     = aws_secretsmanager_secret.callback.id
  secret_string = random_password.callback.result
}

# ---------- Thumbnail Lambda (triggered by S3 upload event) ----------
data "archive_file" "thumbnail" {
  type        = "zip"
  source_dir  = "${path.module}/../../lambda/thumbnail/build"
  output_path = "${path.module}/thumbnail.zip"
}

resource "aws_iam_role" "lambda" {
  name               = "cse415-gallery-thumbnail"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_logs" {
  role       = aws_iam_role.lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "lambda" {
  name   = "thumbnail-access"
  role   = aws_iam_role.lambda.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["s3:GetObject"], Resource = "${aws_s3_bucket.photos.arn}/uploads/*" },
      { Effect = "Allow", Action = ["s3:PutObject"], Resource = "${aws_s3_bucket.photos.arn}/thumbs/*" },
      { Effect = "Allow", Action = ["secretsmanager:GetSecretValue"], Resource = aws_secretsmanager_secret.callback.arn },
    ]
  })
}

resource "aws_cloudwatch_log_group" "thumbnail" {
  name              = "/aws/lambda/cse415-gallery-thumbnail"
  retention_in_days = 7
}

resource "aws_lambda_function" "thumbnail" {
  function_name    = "cse415-gallery-thumbnail"
  role             = aws_iam_role.lambda.arn
  runtime          = "python3.12"
  handler          = "handler.handler"
  filename         = data.archive_file.thumbnail.output_path
  source_code_hash = data.archive_file.thumbnail.output_base64sha256
  timeout          = 30
  memory_size      = 512
  environment {
    variables = {
      CALLBACK_URL        = local.callback_url
      CALLBACK_SECRET_ARN = aws_secretsmanager_secret.callback.arn
    }
  }
  depends_on = [aws_cloudwatch_log_group.thumbnail]
}

resource "aws_lambda_permission" "s3" {
  statement_id  = "AllowS3Invoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.thumbnail.function_name
  principal     = "s3.amazonaws.com"
  source_arn    = aws_s3_bucket.photos.arn
}

resource "aws_s3_bucket_notification" "uploads" {
  bucket = aws_s3_bucket.photos.id
  lambda_function {
    lambda_function_arn = aws_lambda_function.thumbnail.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "uploads/"
  }
  depends_on = [aws_lambda_permission.s3]
}

# ---------- Identity used by the Azure API to presign S3 URLs ----------
# Its keys are stored only in Azure Key Vault (see infra/azure).
resource "aws_iam_user" "presigner" {
  name = "cse415-gallery-azure-api"
}

resource "aws_iam_user_policy" "presigner" {
  name   = "presign-photos"
  user   = aws_iam_user.presigner.name
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
      Resource = "${aws_s3_bucket.photos.arn}/*"
    }]
  })
}

resource "aws_iam_access_key" "presigner" {
  user = aws_iam_user.presigner.name
}
