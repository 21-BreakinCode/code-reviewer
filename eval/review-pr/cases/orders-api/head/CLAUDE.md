# orders-api

- MUST: every route that changes data calls `audit.record()` before it returns.
- Money is an integer number of cents. Never store or compare a float amount.
- SQL goes through `app/db.py` with bound parameters.
- An endpoint returns 502 when an upstream service fails.
