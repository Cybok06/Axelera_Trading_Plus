"""Assigned agent complaints backed by Supabase."""
from flask import Blueprint
from services import agent_reports_sql
agent_complaints_bp = Blueprint('agent_complaints', __name__, url_prefix='/agent/complaints')

@agent_complaints_bp.get('/', endpoint='agent_complaints_home')
def agent_complaints_home():
    return agent_reports_sql.complaints()

@agent_complaints_bp.post('/<complaint_id>/status')
def agent_update_complaint_status(complaint_id):
    return agent_reports_sql.complaint_status(complaint_id)
