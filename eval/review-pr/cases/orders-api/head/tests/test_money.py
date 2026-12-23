from app.money import format_cents, to_cents


def test_to_cents():
    assert to_cents("12.50") == 1250


def test_format_cents():
    assert format_cents(1250) == "12.50"
    assert format_cents(-5) == "-0.05"
