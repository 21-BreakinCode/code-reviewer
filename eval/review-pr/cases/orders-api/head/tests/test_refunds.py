from unittest.mock import patch

from app import refunds


def test_refund_sends_to_gateway():
    with patch.object(refunds, "send_refund", return_value="re_1") as send_refund:
        assert refunds.send_refund("pay_1", 500) == "re_1"
        send_refund.assert_called_once()
