from flask import Flask


def create_app():
    from app import export, orders, refunds, reports

    app = Flask(__name__)
    app.register_blueprint(orders.bp)
    app.register_blueprint(reports.bp)
    app.register_blueprint(refunds.bp)
    app.register_blueprint(export.bp)
    return app
