from flask import Blueprint, jsonify

from app.auth import require_role
from app.money import format_cents
from app.orders import get_order

bp = Blueprint("reports", __name__)


@bp.get("/reports/orders/<int:order_id>")
@require_role("support")
def order_report(order_id):
    order = get_order(order_id)
    return jsonify({"id": order["id"], "status": order["status"], "total": format_cents(order["total_cents"])})
