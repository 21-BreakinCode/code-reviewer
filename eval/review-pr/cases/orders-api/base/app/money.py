from decimal import ROUND_HALF_UP, Decimal


def to_cents(amount):
    """Turn a decimal text such as "19.99" into cents."""
    return int((Decimal(amount) * 100).quantize(Decimal("1"), rounding=ROUND_HALF_UP))


def format_cents(cents):
    sign = "-" if cents < 0 else ""
    return f"{sign}{abs(cents) // 100}.{abs(cents) % 100:02d}"
