from flask import Flask


def create_app():
    from app import orders, reports

    app = Flask(__name__)
    app.register_blueprint(orders.bp)
    app.register_blueprint(reports.bp)
    return app
