"""Agent cash closing summary backed by Supabase."""
from flask import Blueprint
from services.agent_auxiliary_sql import sales_close
sales_close_agent_bp = Blueprint('sales_close_agent', __name__, url_prefix='/sales-close')

@sales_close_agent_bp.route('/')
def view_sales_close():
    return sales_close()
