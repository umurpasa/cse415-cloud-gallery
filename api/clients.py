"""Lazily created clients. Secrets come from Key Vault, never from app settings."""
import os
from functools import lru_cache

import boto3
from azure.cosmos import CosmosClient
from azure.identity import ManagedIdentityCredential
from azure.keyvault.secrets import SecretClient
from botocore.config import Config


@lru_cache
def credential() -> ManagedIdentityCredential:
    return ManagedIdentityCredential(client_id=os.environ["AZURE_CLIENT_ID"])


@lru_cache
def secret(name: str) -> str:
    client = SecretClient(vault_url=os.environ["KEY_VAULT_URI"], credential=credential())
    return client.get_secret(name).value


@lru_cache
def photos_container():
    client = CosmosClient(os.environ["COSMOS_ENDPOINT"], credential=credential())
    db = client.get_database_client(os.environ["COSMOS_DATABASE"])
    return db.get_container_client(os.environ["COSMOS_CONTAINER"])


@lru_cache
def s3():
    region = os.environ["S3_REGION"]
    return boto3.client(
        "s3",
        region_name=region,
        endpoint_url=f"https://s3.{region}.amazonaws.com",
        aws_access_key_id=secret("aws-access-key-id"),
        aws_secret_access_key=secret("aws-secret-access-key"),
        config=Config(signature_version="s3v4"),
    )


def bucket() -> str:
    return os.environ["S3_BUCKET"]
