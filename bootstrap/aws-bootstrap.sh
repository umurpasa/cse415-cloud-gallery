#!/usr/bin/env bash
# One-time AWS bootstrap. Run in AWS CloudShell (region eu-central-1).
# Creates what Terraform cannot create for itself:
#   - S3 bucket for Terraform remote state
#   - GitHub OIDC provider + IAM role for GitHub Actions (no access keys)
#   - budget alert
set -euo pipefail

# GitHub now puts immutable owner/repo IDs in the OIDC subject:
#   repo:<owner>@<owner_id>/<repo>@<repo_id>:...
OIDC_REPO="umurpasa@55125651/cse415-cloud-gallery@1482225649"
REGION="eu-central-1"
BUDGET_EMAIL="${BUDGET_EMAIL:?set BUDGET_EMAIL=you@example.com before running}"

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
STATE_BUCKET="tfstate-cse415-${ACCOUNT_ID}"

echo "Creating budget alert (USD 5/month)..."
aws budgets create-budget --account-id "$ACCOUNT_ID" \
  --budget '{"BudgetName":"monthly-5usd","BudgetLimit":{"Amount":"5","Unit":"USD"},"TimeUnit":"MONTHLY","BudgetType":"COST"}' \
  --notifications-with-subscribers "[
    {\"Notification\":{\"NotificationType\":\"ACTUAL\",\"ComparisonOperator\":\"GREATER_THAN\",\"Threshold\":50,\"ThresholdType\":\"PERCENTAGE\"},
     \"Subscribers\":[{\"SubscriptionType\":\"EMAIL\",\"Address\":\"$BUDGET_EMAIL\"}]},
    {\"Notification\":{\"NotificationType\":\"FORECASTED\",\"ComparisonOperator\":\"GREATER_THAN\",\"Threshold\":100,\"ThresholdType\":\"PERCENTAGE\"},
     \"Subscribers\":[{\"SubscriptionType\":\"EMAIL\",\"Address\":\"$BUDGET_EMAIL\"}]}
  ]" 2>/dev/null && echo "budget created" || echo "budget already exists (or failed - check Billing > Budgets)"

echo "Creating state bucket..."
if ! aws s3api head-bucket --bucket "$STATE_BUCKET" 2>/dev/null; then
  aws s3api create-bucket --bucket "$STATE_BUCKET" --region "$REGION" \
    --create-bucket-configuration LocationConstraint="$REGION" >/dev/null
fi
aws s3api put-bucket-versioning --bucket "$STATE_BUCKET" --versioning-configuration Status=Enabled
aws s3api put-public-access-block --bucket "$STATE_BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

echo "Creating GitHub OIDC provider..."
OIDC_ARN="arn:aws:iam::${ACCOUNT_ID}:oidc-provider/token.actions.githubusercontent.com"
aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$OIDC_ARN" >/dev/null 2>&1 || \
  aws iam create-open-id-connect-provider --url https://token.actions.githubusercontent.com \
    --client-id-list sts.amazonaws.com >/dev/null

echo "Creating GitHub Actions role..."
cat > /tmp/trust.json <<EOF
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": {"Federated": "$OIDC_ARN"},
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": {"token.actions.githubusercontent.com:aud": "sts.amazonaws.com"},
      "StringLike": {"token.actions.githubusercontent.com:sub": "repo:${OIDC_REPO}:*"}
    }
  }]
}
EOF
if aws iam get-role --role-name gh-actions-cse415 >/dev/null 2>&1; then
  aws iam update-assume-role-policy --role-name gh-actions-cse415 --policy-document file:///tmp/trust.json
else
  aws iam create-role --role-name gh-actions-cse415 --assume-role-policy-document file:///tmp/trust.json >/dev/null
fi
# Broad on purpose: Terraform creates IAM roles, S3, Lambda, Secrets Manager. Scoped to this repo only.
aws iam attach-role-policy --role-name gh-actions-cse415 --policy-arn arn:aws:iam::aws:policy/AdministratorAccess

cat <<EOF

==== Copy everything below into the chat ====
AWS_ROLE_ARN=arn:aws:iam::${ACCOUNT_ID}:role/gh-actions-cse415
AWS_REGION=$REGION
TFSTATE_AWS_BUCKET=$STATE_BUCKET
EOF
