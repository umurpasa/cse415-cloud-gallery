#!/usr/bin/env bash
# One-time Azure bootstrap. Run in Azure Cloud Shell (Bash).
# Creates what Terraform cannot create for itself:
#   - storage account for Terraform remote state
#   - Entra app + service principal used by GitHub Actions (OIDC, no secret)
#   - budget alert
set -euo pipefail

# GitHub now puts immutable owner/repo IDs in the OIDC subject:
#   repo:<owner>@<owner_id>/<repo>@<repo_id>:...
OIDC_REPO="umurpasa@55125651/cse415-cloud-gallery@1482225649"
LOCATION="swedencentral"
STATE_RG="tfstate-rg"
BUDGET_EMAIL="${BUDGET_EMAIL:?set BUDGET_EMAIL=you@example.com before running}"

SUB_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)

echo "Registering resource providers..."
for ns in Microsoft.Storage Microsoft.Web Microsoft.DocumentDB Microsoft.KeyVault Microsoft.Insights Microsoft.OperationalInsights Microsoft.Consumption; do
  az provider register --namespace "$ns" -o none
done

echo "Creating state storage..."
az group create -n "$STATE_RG" -l "$LOCATION" -o none
SA_NAME="tfstate$(echo -n "$SUB_ID" | md5sum | cut -c1-10)"
az storage account create -n "$SA_NAME" -g "$STATE_RG" -l "$LOCATION" \
  --sku Standard_LRS --min-tls-version TLS1_2 --allow-blob-public-access false -o none
az storage account blob-service-properties update --account-name "$SA_NAME" -g "$STATE_RG" \
  --enable-versioning true -o none
SA_ID=$(az storage account show -n "$SA_NAME" -g "$STATE_RG" --query id -o tsv)
az storage container create --name tfstate --account-name "$SA_NAME" --auth-mode login -o none 2>/dev/null || \
  az storage container create --name tfstate --account-name "$SA_NAME" -o none

echo "Creating GitHub Actions identity..."
APP_ID=$(az ad app list --display-name gh-actions-cse415 --query "[0].appId" -o tsv)
if [ -z "$APP_ID" ]; then
  APP_ID=$(az ad app create --display-name gh-actions-cse415 --query appId -o tsv)
fi
az ad sp show --id "$APP_ID" -o none 2>/dev/null || az ad sp create --id "$APP_ID" -o none
SP_OID=$(az ad sp show --id "$APP_ID" --query id -o tsv)

add_fic () {
  local name=$1 subject=$2
  az ad app federated-credential delete --id "$APP_ID" --federated-credential-id "$name" -o none 2>/dev/null || true
  az ad app federated-credential create --id "$APP_ID" --parameters "{
    \"name\": \"$name\",
    \"issuer\": \"https://token.actions.githubusercontent.com\",
    \"subject\": \"$subject\",
    \"audiences\": [\"api://AzureADTokenExchange\"]
  }" -o none
}
add_fic gh-main "repo:${OIDC_REPO}:ref:refs/heads/main"
add_fic gh-pr   "repo:${OIDC_REPO}:pull_request"

echo "Assigning roles..."
# Owner: Terraform creates role assignments (Function -> Key Vault / Cosmos)
az role assignment create --assignee-object-id "$SP_OID" --assignee-principal-type ServicePrincipal \
  --role Owner --scope "/subscriptions/$SUB_ID" -o none 2>/dev/null || true
az role assignment create --assignee-object-id "$SP_OID" --assignee-principal-type ServicePrincipal \
  --role "Storage Blob Data Contributor" --scope "$SA_ID" -o none 2>/dev/null || true

echo "Granting Graph permission (Terraform creates the login app registration)..."
GRAPH=00000003-0000-0000-c000-000000000000
APP_RW_OWNEDBY=18a4783c-866b-4cc7-a460-3d5e5662c884
az ad app permission add --id "$APP_ID" --api "$GRAPH" --api-permissions "${APP_RW_OWNEDBY}=Role" -o none 2>/dev/null || true
sleep 15
az ad app permission admin-consent --id "$APP_ID" || echo "!! admin consent failed - tell Claude"

echo "Creating budget alert (USD 5/month)..."
START=$(date +%Y-%m-01)
az rest --method put \
  --url "https://management.azure.com/subscriptions/$SUB_ID/providers/Microsoft.Consumption/budgets/monthly-5usd?api-version=2023-05-01" \
  --body "{
    \"properties\": {
      \"category\": \"Cost\", \"amount\": 5, \"timeGrain\": \"Monthly\",
      \"timePeriod\": {\"startDate\": \"${START}T00:00:00Z\", \"endDate\": \"2027-12-31T00:00:00Z\"},
      \"notifications\": {
        \"actual50\": {\"enabled\": true, \"operator\": \"GreaterThan\", \"threshold\": 50, \"contactEmails\": [\"$BUDGET_EMAIL\"]},
        \"forecast100\": {\"enabled\": true, \"operator\": \"GreaterThan\", \"threshold\": 100, \"thresholdType\": \"Forecasted\", \"contactEmails\": [\"$BUDGET_EMAIL\"]}
      }
    }
  }" -o none \
  && echo "budget created" \
  || echo "!! budget via CLI failed - create it in portal: Cost Management > Budgets"

cat <<EOF

==== Copy everything below into the chat ====
AZURE_CLIENT_ID=$APP_ID
AZURE_TENANT_ID=$TENANT_ID
AZURE_SUBSCRIPTION_ID=$SUB_ID
TFSTATE_AZURE_SA=$SA_NAME
EOF
