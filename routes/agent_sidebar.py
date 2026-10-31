"""Agent menu counts from the authenticated Supabase account."""
from flask import Blueprint
from login import get_current_identity
from services import agent_auxiliary_sql
agent_sidebar_bp = Blueprint('agent_sidebar', __name__)

@agent_sidebar_bp.app_context_processor
def inject_agent_sidebar_data():
    identity = get_current_identity()
    if not identity.get('is_authenticated') or identity.get('role') != 'agent':
        return {'agent_unsolved_complaints': 0}
    return {'agent_unsolved_complaints': agent_auxiliary_sql.summary(identity['user_id'])['complaints_count']}
