from flask import Blueprint, abort, jsonify

from app import audit
from app.auth import current_user
from app.db import execute, fetch_all, fetch_one

bp = Blueprint("orders", __name__)


def get_order(order_id):
    order = fetch_one("SELECT * FROM orders WHERE id = %s", (order_id,))
    if order is None:
        abort(404)
    return order


@bp.get("/orders")
def list_orders():
    return jsonify(fetch_all("SELECT * FROM orders WHERE customer_id = %s ORDER BY id", (current_user()["id"],)))


@bp.get("/orders/<int:order_id>")
def show_order(order_id):
    order = get_order(order_id)
    if order["customer_id"] != current_user()["id"]:
        abort(404)
    return jsonify(order)


@bp.post("/orders/<int:order_id>/cancel")
def cancel_order(order_id):
    order = get_order(order_id)
    if order["customer_id"] != current_user()["id"]:
        abort(404)
    if order["status"] != "open":
        abort(409)
    execute("UPDATE orders SET status = 'cancelled' WHERE id = %s", (order_id,))
    audit.record("order.cancel", order_id)
    return jsonify({"status": "cancelled"})
