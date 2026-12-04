# Read-only portal access for the project owner (for inspecting the system).
# Key Vault Reader shows secret names and metadata, not their values.

resource "azurerm_role_assignment" "kv_admin_reader" {
  count                = var.admin_object_id == "" ? 0 : 1
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Reader"
  principal_id         = var.admin_object_id
}

# Built-in "Cosmos DB Built-in Data Reader"
resource "azurerm_cosmosdb_sql_role_assignment" "admin_reader" {
  count               = var.admin_object_id == "" ? 0 : 1
  resource_group_name = azurerm_resource_group.main.name
  account_name        = azurerm_cosmosdb_account.main.name
  role_definition_id  = "${azurerm_cosmosdb_account.main.id}/sqlRoleDefinitions/00000000-0000-0000-0000-000000000001"
  principal_id        = var.admin_object_id
  scope               = azurerm_cosmosdb_account.main.id
}
