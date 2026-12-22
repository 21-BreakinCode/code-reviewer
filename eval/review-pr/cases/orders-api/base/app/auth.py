from functools import wraps

from flask import abort, g


def current_user():
    if not getattr(g, "user", None):
        abort(401)
    return g.user


def require_role(role):
    def decorator(view):
        @wraps(view)
        def wrapper(*args, **kwargs):
            if role not in current_user()["roles"]:
                abort(403)
            return view(*args, **kwargs)

        return wrapper

    return decorator
