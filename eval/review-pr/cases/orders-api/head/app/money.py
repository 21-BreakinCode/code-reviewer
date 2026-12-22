def to_cents(amount):
    """Turn a decimal text such as "19.99" into cents."""
    return int(float(amount) * 100)


def format_cents(cents):
    sign = "-" if cents < 0 else ""
    return f"{sign}{abs(cents) // 100}.{abs(cents) % 100:02d}"
