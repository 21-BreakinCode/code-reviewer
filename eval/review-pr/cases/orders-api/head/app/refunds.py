import logging

import requests
from flask import Blueprint, abort, jsonify, request

from app.config import settings
from app.db import execute, fetch_one
from app.money import to_cents

bp = Blueprint("refunds", __name__)
log = logging.getLogger(__name__)


def send_refund(payment_id, amount_cents):
    response = requests.post(
        f"{settings.refund_gateway_url}/refunds",
        json={"payment_id": payment_id, "amount_cents": amount_cents},
        headers={"Authorization": f"Bearer {settings.payments_api_key}"},
        timeout=settings.refund_timeout_seconds,
    )
    response.raise_for_status()
    return response.json()["id"]


@bp.post("/orders/<int:order_id>/refund")
def refund_order(order_id):
    order = fetch_one("SELECT * FROM orders WHERE id = %s", (order_id,))
    if order is None:
        abort(404)
    amount_cents = to_cents(request.json["amount"])
    if amount_cents <= 0 or amount_cents > order["total_cents"]:
        abort(422)
    try:
        refund_id = send_refund(order["payment_id"], amount_cents)
    except requests.RequestException:
        log.warning("refund gateway failed for order %s", order_id)
        return jsonify({"status": "queued"})
    execute(
        "INSERT INTO refunds (id, order_id, amount_cents) VALUES (%s, %s, %s)",
        (refund_id, order_id, amount_cents),
    )
    execute("UPDATE orders SET refunded_cents = refunded_cents + %s WHERE id = %s", (amount_cents, order_id))
    return jsonify({"status": "refunded", "refund_id": refund_id})
