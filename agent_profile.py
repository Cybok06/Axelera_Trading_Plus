"""Profile and login history for the authenticated agent."""
from flask import Blueprint, abort, render_template
from services import agent_reports_sql
from services import auth_store
from services.login_audit import get_login_logs_for_user, get_login_stats_for_user, annotate_login_logs
agent_profile_bp = Blueprint('agent_profile', __name__)

@agent_profile_bp.get('/agent/profile')
def profile():
    uid = agent_reports_sql.identity()['user_id']
    user = auth_store.find_user(uid)
    if not user:
        abort(404)
    return render_template('agent_profile.html', agent=user,
        login_logs=annotate_login_logs(get_login_logs_for_user(uid,limit=5)),
        login_stats=get_login_stats_for_user(uid,days=30))
