variable "location" {
  type    = string
  default = "swedencentral"
}

variable "api_app_name" {
  description = "Globally unique Function App name (also used by infra/aws for the callback URL)"
  type        = string
}

variable "aws_state_bucket" {
  type = string
}

variable "aws_region" {
  type    = string
  default = "eu-central-1"
}

variable "admin_object_id" {
  description = "Object ID of the human admin; gets read-only access to Key Vault metadata and Cosmos DB data for the portal"
  type        = string
  default     = ""
}
