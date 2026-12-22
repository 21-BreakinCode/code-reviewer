import os
from dataclasses import dataclass


def required(name):
    value = os.environ.get(name)
    if not value:
        raise RuntimeError(f"{name} is not set")
    return value


@dataclass(frozen=True)
class Settings:
    database_url: str = required("DATABASE_URL")
    payments_api_key: str = required("PAYMENTS_API_KEY")
    refund_gateway_url: str = required("REFUND_GATEWAY_URL")
    refund_timeout_seconds: int = int(os.environ.get("REFUND_TIMEOUT_SECONDS", "10"))


settings = Settings()
