output "resource_group" {
  value = azurerm_resource_group.main.name
}

output "web_url" {
  value = local.web_origin
}

output "web_storage_account" {
  value = azurerm_storage_account.web.name
}

output "api_url" {
  value = "https://${azurerm_function_app_flex_consumption.api.default_hostname}"
}

output "entra_client_id" {
  value = azuread_application.gallery.client_id
}

output "entra_tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "key_vault_name" {
  value = azurerm_key_vault.main.name
}
