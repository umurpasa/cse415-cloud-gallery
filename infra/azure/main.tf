terraform {
  required_version = ">= 1.10"
  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.40" }
    azuread = { source = "hashicorp/azuread", version = "~> 3.4" }
    random  = { source = "hashicorp/random", version = "~> 3.6" }
    time    = { source = "hashicorp/time", version = "~> 0.12" }
  }
  # storage_account_name passed with -backend-config in the workflow
  backend "azurerm" {
    resource_group_name = "tfstate-rg"
    container_name      = "tfstate"
    key                 = "gallery/azure.tfstate"
    use_oidc            = true
    use_azuread_auth    = true
  }
}

provider "azurerm" {
  features {
    key_vault {
      purge_soft_delete_on_destroy = true
    }
  }
  storage_use_azuread = true
}

provider "azuread" {}

data "azurerm_client_config" "current" {}
data "azuread_client_config" "current" {}

# AWS outputs: bucket name, presigner keys, callback secret.
data "terraform_remote_state" "aws" {
  backend = "s3"
  config = {
    bucket = var.aws_state_bucket
    key    = "gallery/aws.tfstate"
    region = var.aws_region
  }
}

locals {
  aws    = data.terraform_remote_state.aws.outputs
  suffix = substr(md5(data.azurerm_client_config.current.subscription_id), 0, 6)
  tags   = { project = "cse415-gallery", managed_by = "terraform", course = "CSE415" }
}

resource "azurerm_resource_group" "main" {
  name     = "cse415-gallery-rg"
  location = var.location
  tags     = local.tags
}

# Identity of the API. Used for function host storage, Key Vault and Cosmos DB,
# so the API holds no keys for Azure services.
resource "azurerm_user_assigned_identity" "api" {
  name                = "id-gallery-api"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  tags                = local.tags
}
