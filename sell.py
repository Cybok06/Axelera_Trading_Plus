"""Supabase-backed workflow routes."""
from flask import Blueprint
from flask_login import login_required
from services import agent_pages_sql

sell_bp = Blueprint('sell', __name__, url_prefix='/sell')

@sell_bp.route('/', methods=['GET'])
@login_required
def sell_product_page():
    from services import agent_pages_sql
    return agent_pages_sql.sell_page()


@sell_bp.route('/', methods=['POST'])
@login_required
def sell_product():
    from services import agent_pages_sql
    return agent_pages_sql.sell()
