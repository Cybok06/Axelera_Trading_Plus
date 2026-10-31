"""Agent sales history backed by Supabase aggregates."""
from flask import Blueprint
from services import agent_reports_sql
agent_sales_history_bp = Blueprint('agent_sales_history', __name__, url_prefix='/agent/sales-history')

@agent_sales_history_bp.get('/')
def agent_sales_history_page():
    return agent_reports_sql.sales_page()

@agent_sales_history_bp.get('/data')
def agent_sales_history_data():
    return agent_reports_sql.sales_data()

@agent_sales_history_bp.get('/agent/<agent_id>/details')
def agent_sales_history_agent_details(agent_id):
    return agent_reports_sql.sales_data(agent_id)
