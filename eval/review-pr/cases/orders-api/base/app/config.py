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


settings = Settings()
