# Microsoft Entra ID app registration: the SPA signs users in and requests an
# access token for the API scope; the API validates that token.

resource "random_uuid" "scope" {}

resource "azuread_application" "gallery" {
  display_name     = "CSE415 Cloud Gallery"
  sign_in_audience = "AzureADMyOrg"
  owners           = [data.azuread_client_config.current.object_id]

  api {
    requested_access_token_version = 2
    oauth2_permission_scope {
      id                         = random_uuid.scope.result
      value                      = "access_as_user"
      type                       = "User"
      admin_consent_display_name = "Access the gallery API"
      admin_consent_description  = "Allows the app to call the gallery API as the signed-in user."
      user_consent_display_name  = "Access your gallery"
      user_consent_description   = "Allows the app to manage your photos."
      enabled                    = true
    }
  }

  single_page_application {
    redirect_uris = [
      "${local.web_origin}/",
      "http://localhost:5500/",
    ]
  }

  # The identifier URI is managed by azuread_application_identifier_uri below.
  lifecycle {
    ignore_changes = [identifier_uris]
  }
}

resource "azuread_application_identifier_uri" "gallery" {
  application_id = azuread_application.gallery.id
  identifier_uri = "api://${azuread_application.gallery.client_id}"
}

resource "azuread_service_principal" "gallery" {
  client_id = azuread_application.gallery.client_id
  owners    = [data.azuread_client_config.current.object_id]
}
