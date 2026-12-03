# ---------- Front end: Storage static website ----------
# Static Web Apps is not offered in the regions this Azure for Students
# subscription may use, so the site is served from a storage account.
resource "azurerm_storage_account" "web" {
  name                     = "stgalleryweb${local.suffix}"
  resource_group_name      = azurerm_resource_group.main.name
  location                 = azurerm_resource_group.main.location
  account_tier             = "Standard"
  account_replication_type = "LRS"
  account_kind             = "StorageV2"
  min_tls_version          = "TLS1_2"
  tags                     = local.tags
}

# The pipeline uploads the site with its Entra identity (no account key).
resource "azurerm_role_assignment" "web_pipeline" {
  scope                = azurerm_storage_account.web.id
  role_definition_name = "Storage Blob Data Owner"
  principal_id         = data.azurerm_client_config.current.object_id
}

resource "time_sleep" "web_rbac" {
  depends_on      = [azurerm_role_assignment.web_pipeline]
  create_duration = "60s"
}

resource "azurerm_storage_account_static_website" "web" {
  storage_account_id = azurerm_storage_account.web.id
  index_document     = "index.html"
  error_404_document = "index.html"
  depends_on         = [time_sleep.web_rbac]
}

locals {
  web_origin = trimsuffix(azurerm_storage_account.web.primary_web_endpoint, "/")
}

# ---------- API: Azure Functions, Flex Consumption (scales to zero) ----------
resource "azurerm_storage_account" "func" {
  name                            = "stgalleryfn${local.suffix}"
  resource_group_name             = azurerm_resource_group.main.name
  location                        = azurerm_resource_group.main.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false # identity-based access only
  tags                            = local.tags
}

resource "azurerm_storage_container" "deploy" {
  name                  = "deployments"
  storage_account_id    = azurerm_storage_account.func.id
  container_access_type = "private"
}

resource "azurerm_role_assignment" "func_storage" {
  for_each = toset([
    "Storage Blob Data Owner",
    "Storage Queue Data Contributor",
    "Storage Table Data Contributor",
  ])
  scope                = azurerm_storage_account.func.id
  role_definition_name = each.value
  principal_id         = azurerm_user_assigned_identity.api.principal_id
}

resource "azurerm_service_plan" "api" {
  name                = "plan-gallery-api"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  os_type             = "Linux"
  sku_name            = "FC1"
  tags                = local.tags
}

resource "azurerm_function_app_flex_consumption" "api" {
  name                = var.api_app_name
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  service_plan_id     = azurerm_service_plan.api.id
  https_only          = true

  storage_container_type            = "blobContainer"
  storage_container_endpoint        = "${azurerm_storage_account.func.primary_blob_endpoint}${azurerm_storage_container.deploy.name}"
  storage_authentication_type       = "UserAssignedIdentity"
  storage_user_assigned_identity_id = azurerm_user_assigned_identity.api.id

  runtime_name           = "python"
  runtime_version        = "3.11"
  maximum_instance_count = 40
  instance_memory_in_mb  = 2048

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.api.id]
  }

  site_config {
    cors {
      allowed_origins = [
        local.web_origin,
        "http://localhost:5500",
      ]
    }
  }

  # Only names and addresses here; secret values live in Key Vault.
  app_settings = {
    AzureWebJobsStorage__accountName = azurerm_storage_account.func.name
    AzureWebJobsStorage__credential  = "managedidentity"
    AzureWebJobsStorage__clientId    = azurerm_user_assigned_identity.api.client_id

    AZURE_CLIENT_ID     = azurerm_user_assigned_identity.api.client_id
    KEY_VAULT_URI       = azurerm_key_vault.main.vault_uri
    COSMOS_ENDPOINT     = azurerm_cosmosdb_account.main.endpoint
    COSMOS_DATABASE     = azurerm_cosmosdb_sql_database.gallery.name
    COSMOS_CONTAINER    = azurerm_cosmosdb_sql_container.photos.name
    S3_BUCKET           = local.aws.bucket_name
    S3_REGION           = local.aws.region
    ENTRA_TENANT_ID     = data.azurerm_client_config.current.tenant_id
    ENTRA_API_CLIENT_ID = azuread_application.gallery.client_id
  }

  depends_on = [azurerm_role_assignment.func_storage]
  tags       = local.tags
}
