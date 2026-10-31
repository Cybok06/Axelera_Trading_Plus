"""Agent commission account backed by Supabase."""
from flask import Blueprint
from services import agent_reports_sql
agent_account_bp = Blueprint('agent_account', __name__)

@agent_account_bp.route('/agent/account_balance')
def account_balance():
    return agent_reports_sql.commissions()
