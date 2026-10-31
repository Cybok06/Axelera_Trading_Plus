"""Supabase-backed workflow routes."""
from flask import Blueprint
from flask_login import login_required
from services import agent_pages_sql

product_bp = Blueprint('product', __name__)

@product_bp.route('/', methods=['GET'])
def index():
    from services import agent_pages_sql
    return agent_pages_sql.products_page()


@product_bp.route('/products', methods=['GET'])
def products():
    from services import agent_pages_sql
    return agent_pages_sql.products_page()
