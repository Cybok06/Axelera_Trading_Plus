"""Owned card closure history backed by Supabase."""
from flask import Blueprint
from services import agent_reports_sql
agent_closed_cards_bp = Blueprint('agent_closed_cards', __name__, url_prefix='/agent')

@agent_closed_cards_bp.get('/closed-cards')
def my_closed_cards_page():
    return agent_reports_sql.closed_cards()
