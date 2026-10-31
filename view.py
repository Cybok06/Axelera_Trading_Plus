"""Ownership-scoped customer profiles, statements, and lifecycle routes on SQL."""
import os
from flask import Blueprint, jsonify, send_from_directory
view_bp = Blueprint('view', __name__, url_prefix='/view')
UPLOAD_FOLDER = os.path.join(os.path.dirname(__file__), 'static', 'uploads')

@view_bp.get('/customer-options')
def customer_options():
    from services.agent_pages_sql import customer_options
    return customer_options()

@view_bp.route('/customers', methods=['GET'])
def view_customers():
    from services import agent_pages_sql
    return agent_pages_sql.customers_page()


@view_bp.route('/customers/ajax', methods=['GET'])
def view_customers_ajax():
    from services import agent_pages_sql
    return agent_pages_sql.customers_ajax()


@view_bp.route('/customers/<customer_id>/favorite', methods=['POST'])
def toggle_customer_favorite(customer_id):
    from services import agent_pages_sql
    return agent_pages_sql.favorite(customer_id)


@view_bp.route('/customers/<customer_id>/favorite/toggle', methods=['POST'])
def toggle_customer_favorite_toggle(customer_id):
    from services.agent_pages_sql import favorite
    return favorite(customer_id)


@view_bp.route('/customer/<customer_id>', methods=['GET'])
def view_customer_profile(customer_id):
    from services import agent_pages_sql
    return agent_pages_sql.customer_profile(customer_id)


@view_bp.route('/customer/<customer_id>/report.pdf', methods=['GET'])
def customer_report_pdf(customer_id):
    from services.agent_pages_sql import customer_report
    return customer_report(customer_id)


@view_bp.route('/customer/<customer_id>/tab/payments', methods=['GET'])
def customer_tab_payments(customer_id):
    from services import agent_pages_sql
    return agent_pages_sql.customer_tab(customer_id,'payments')


@view_bp.route('/customer/<customer_id>/tab/withdrawals', methods=['GET'])
def customer_tab_withdrawals(customer_id):
    from services import agent_pages_sql
    return agent_pages_sql.customer_tab(customer_id,'withdrawals')


@view_bp.route('/customer/<customer_id>/tab/products', methods=['GET'])
def customer_tab_products(customer_id):
    from services import agent_pages_sql
    return agent_pages_sql.customer_tab(customer_id,'products')


@view_bp.route('/customer/<customer_id>/tab/susu', methods=['GET'])
def customer_tab_susu(customer_id):
    from services import agent_pages_sql
    return agent_pages_sql.customer_tab(customer_id,'susu')


@view_bp.route('/customer/<customer_id>/tab/penalties', methods=['GET'])
def customer_tab_penalties(customer_id):
    from services import agent_pages_sql
    return agent_pages_sql.customer_tab(customer_id,'penalties')


@view_bp.route('/customer/<customer_id>/submit_for_packaging/<int:product_index>', methods=['POST'])
def submit_for_packaging(customer_id, product_index):
    from services import agent_pages_sql
    return agent_pages_sql.package_submit(customer_id,product_index)


@view_bp.route('/customer/<customer_id>/mark_delivered/<int:product_index>', methods=['POST'])
def mark_product_delivered(customer_id, product_index):
    from services.agent_auxiliary_sql import confirm_delivery
    return confirm_delivery(customer_id,product_index)


@view_bp.route('/customer/<customer_id>/update_details', methods=['POST'])
def update_customer_details(customer_id):
    from services import agent_pages_sql
    return agent_pages_sql.customer_update(customer_id)


@view_bp.route('/customer/<customer_id>/change_history', methods=['GET'])
def get_customer_change_history(customer_id):
    from services import agent_pages_sql
    return agent_pages_sql.history(customer_id)


@view_bp.route('/customer/<customer_id>/update_status/<next_status>', methods=['POST'])
def agent_update_status(customer_id, next_status):
    return jsonify(ok=False,message='Product status changes must follow payment, packaging, and delivery transactions.'),400


@view_bp.route('/customer/<customer_id>/upload_image', methods=['POST'])
def upload_customer_image(customer_id):
    from services.agent_pages_sql import upload_customer
    return upload_customer(customer_id)


@view_bp.route('/uploads/<filename>')
def serve_uploaded_file(filename):
    return send_from_directory(UPLOAD_FOLDER, filename)


@view_bp.route('/customer/<customer_id>/update_location', methods=['POST'])
def update_customer_location(customer_id):
    from services import agent_pages_sql
    return agent_pages_sql.customer_update(customer_id)
