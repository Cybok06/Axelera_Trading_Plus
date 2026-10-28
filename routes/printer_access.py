import hmac
import secrets
from flask import Blueprint, render_template, request, session, redirect, url_for, abort
from login import role_required, get_current_identity
from db import db
from services.printer_access import agent_branch, has_printer_access, set_access

printer_access_bp = Blueprint('printer_access', __name__)


@printer_access_bp.route('/executive/printer-access', methods=['GET', 'POST'])
@role_required('executive')
def page():
    token = session.setdefault('printer_access_csrf', secrets.token_urlsafe(32))
    agents = list(db.users.find({'role': 'agent'}, {'name': 1, 'username': 1, 'branch': 1, 'manager_id': 1}))
    branches = sorted({agent_branch(a) for a in agents if agent_branch(a)} |
                      {str(m.get('branch') or '').strip() for m in db.users.find({'role': 'manager'}, {'branch': 1})
                       if str(m.get('branch') or '').strip()})
    if request.method == 'POST':
        if not hmac.compare_digest(token, request.form.get('csrf', '')):
            abort(403)
        scope, target = request.form.get('scope'), request.form.get('target', '').strip()
        action = request.form.get('action')
        if scope not in ('agent', 'branch') or action not in ('grant', 'revoke', 'inherit'):
            abort(400)
        if (scope == 'agent' and target not in {str(a['_id']) for a in agents}) or (scope == 'branch' and target not in branches):
            abort(400)
        if action == 'inherit' and scope != 'agent':
            abort(400)
        enabled = None if action == 'inherit' else action == 'grant'
        set_access(scope, target, enabled, str(get_current_identity()['user_id']))
        return redirect(url_for('printer_access.page'))
    grants = {g['_id']: g for g in db.printer_access.find({})}
    rows = [{'id': str(a['_id']), 'name': a.get('name') or a.get('username') or str(a['_id']),
             'branch': agent_branch(a), 'enabled': has_printer_access(a['_id']),
             'override': grants.get('agent:' + str(a['_id']), {}).get('enabled')} for a in agents]
    return render_template('printer_access.html', agents=rows, branches=branches, grants=grants, csrf=token)
