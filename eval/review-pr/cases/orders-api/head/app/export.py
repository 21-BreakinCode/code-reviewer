import csv
import io

from flask import Blueprint, Response, request

from app.auth import require_role
from app.db import fetch_all, fetch_one

bp = Blueprint("export", __name__)

COLUMNS = ("id", "status", "total_cents", "created_at")


def cents_to_text(cents):
    whole, rest = divmod(abs(cents), 100)
    text = str(whole) + "." + str(rest).rjust(2, "0")
    return "-" + text if cents < 0 else text


@bp.get("/orders/export")
@require_role("support")
def export_orders():
    sort = request.args.get("sort", "id")
    orders = fetch_all(f"SELECT {', '.join(COLUMNS)}, customer_id FROM orders ORDER BY {sort}")
    output = io.StringIO()
    writer = csv.writer(output)
    writer.writerow(["id", "status", "total", "created_at", "customer_email"])
    for order in orders:
        customer = fetch_one("SELECT email FROM customers WHERE id = %s", (order["customer_id"],))
        writer.writerow(
            [order["id"], order["status"], cents_to_text(order["total_cents"]), order["created_at"], customer["email"]]
        )
    return Response(output.getvalue(), mimetype="text/csv")
