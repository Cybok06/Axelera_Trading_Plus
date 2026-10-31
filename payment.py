"""Supabase-backed workflow routes."""
from flask import Blueprint
from flask_login import login_required
from services import agent_pages_sql, paystack_sql

payment_bp = Blueprint('payment', __name__)
paystack_webhook_bp = Blueprint('paystack_webhook', __name__)

@payment_bp.route('/add_payment', methods=['GET', 'POST'])
@login_required
def add_payment():
    from services import agent_pages_sql
    return agent_pages_sql.add_payment()


@payment_bp.get('/payment-receipts/pending')
@login_required
def pending_receipts():
    from services import sql_receipts
    return sql_receipts.pending()


@payment_bp.post('/payment-receipts/<payment_id>/<action>')
@login_required
def receipt_print_action(payment_id, action):
    from services import sql_receipts
    return sql_receipts.print_action(payment_id,action)


@paystack_webhook_bp.route('/payments/paystack/webhook', methods=['POST'])
def paystack_webhook():
    from services import paystack_sql
    return paystack_sql.webhook()


@paystack_webhook_bp.route('/payments/paystack/status/<reference>', methods=['GET'])
@login_required
def paystack_payment_status(reference):
    from services import paystack_sql
    return paystack_sql.status(reference)


@paystack_webhook_bp.route('/payments/paystack/submit-otp', methods=['POST'])
@login_required
def paystack_submit_otp():
    from services import paystack_sql
    return paystack_sql.otp()


@payment_bp.route('/all_payments', methods=['GET'])
@login_required
def view_all_payments():
    from services import agent_pages_sql
    return agent_pages_sql.all_payments()


@payment_bp.route('/payment/product_paid', methods=['GET'])
def get_product_paid():
    from services import agent_pages_sql
    return agent_pages_sql.product_paid()
