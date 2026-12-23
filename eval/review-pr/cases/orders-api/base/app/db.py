import psycopg

from app.config import settings


def fetch_all(sql, params=()):
    with psycopg.connect(settings.database_url, row_factory=psycopg.rows.dict_row) as conn:
        return conn.execute(sql, params).fetchall()


def fetch_one(sql, params=()):
    rows = fetch_all(sql, params)
    return rows[0] if rows else None


def execute(sql, params=()):
    with psycopg.connect(settings.database_url) as conn:
        conn.execute(sql, params)
