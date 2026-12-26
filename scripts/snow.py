"""Snowflake connection from SNOWFLAKE_* environment variables (key pair, no password)."""
import os

import snowflake.connector
from cryptography.hazmat.primitives import serialization


def connect(**extra):
    key = serialization.load_pem_private_key(os.environ["SNOWFLAKE_PRIVATE_KEY"].encode(), password=None)
    der = key.private_bytes(serialization.Encoding.DER, serialization.PrivateFormat.PKCS8,
                            serialization.NoEncryption())
    return snowflake.connector.connect(
        account=f'{os.environ["SNOWFLAKE_ORGANIZATION_NAME"]}-{os.environ["SNOWFLAKE_ACCOUNT_NAME"]}',
        user=os.environ["SNOWFLAKE_USER"],
        private_key=der,
        role="SYSADMIN",
        **extra,
    )
