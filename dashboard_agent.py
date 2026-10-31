"""Agent dashboard and user-initiated WhatsApp share."""
from datetime import date
from hashlib import sha256
from urllib.parse import quote
from flask import Blueprint, redirect
from services import agent_pages_sql, agent_reports_sql
from services import agent_auxiliary_sql, auth_store
agent_dashboard_bp = Blueprint('dashboard_agent', __name__)

@agent_dashboard_bp.get('/dashboard/agent')
def agent_dashboard():
    agent_reports_sql.identity()
    return agent_pages_sql.dashboard()

@agent_dashboard_bp.get('/dashboard/agent/post-whatsapp')
def post_today_collections_whatsapp():
    uid = agent_reports_sql.identity()['user_id']
    user = auth_store.find_user(uid)
    today = date.today().isoformat()
    reference = 'WAP-' + today.replace('-', '') + '-' + sha256((uid+':'+today).encode()).hexdigest()[:8].upper()
    message = f"Agent Name: {user['name']}, Sales: GHS {agent_auxiliary_sql.summary()['today_total']:,.2f}, Date: {today}, ID: {reference}"
    return redirect('https://wa.me/?text=' + quote(message))
