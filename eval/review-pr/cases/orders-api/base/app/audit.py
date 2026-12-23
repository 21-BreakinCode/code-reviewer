from app.auth import current_user
from app.db import execute


def record(action, subject_id):
    execute(
        "INSERT INTO audit_log (actor_id, action, subject_id) VALUES (%s, %s, %s)",
        (current_user()["id"], action, subject_id),
    )
