variable "region" {
  type    = string
  default = "eu-central-1"
}

variable "api_app_name" {
  description = "Name of the Azure Function App; the Lambda calls back to https://<name>.azurewebsites.net"
  type        = string
}
