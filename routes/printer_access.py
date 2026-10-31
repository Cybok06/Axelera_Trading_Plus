"""Executive printer access: a fast shell with paged agent and lazy branch data."""
import hmac
import re
import secrets
from flask import Blueprint, abort, jsonify, redirect, render_template, request, session, url_for
from login import get_current_identity, role_required
from services.printer_access import set_access

printer_access_bp = Blueprint('printer_access', __name__)
PAGE_SIZE = 25


def _listing():
    from services.agent_sql import rpc
    return rpc('printer_access_listing',dict(p_actor=get_current_identity()['user_id'],
        p_search=request.args.get('q','').strip()[:80],p_branch=request.args.get('branch','').strip()[:100],p_after=request.args.get('after','').strip()[:200]))


def _agents_page():
    data=_listing()
    return jsonify(ok=True,agents=data['agents'],next_cursor=data['next_cursor'])


@printer_access_bp.get('/executive/printer-access/agents')
@role_required('executive')
def agents():
    return _agents_page()


@printer_access_bp.get('/executive/printer-access/branches')
@role_required('executive')
def branches():
    return jsonify(ok=True,branches=_listing()['branches'])


@printer_access_bp.route('/executive/printer-access', methods=['GET', 'POST'])
@role_required('executive')
def page():
    token = session.setdefault('printer_access_csrf', secrets.token_urlsafe(32))
    if request.method == 'POST':
        if not hmac.compare_digest(token, request.form.get('csrf', '')):
            abort(403)
        scope, target = request.form.get('scope'), request.form.get('target', '').strip()
        action = request.form.get('action')
        if scope not in ('agent', 'branch') or action not in ('grant', 'revoke', 'inherit'):
            abort(400)
        if action == 'inherit' and scope != 'agent':
            abort(400)
        enabled = None if action == 'inherit' else action == 'grant'
        set_access(scope, target, enabled, str(get_current_identity()['user_id']))
        if request.headers.get('X-Requested-With', '').lower() == 'xmlhttprequest':
            return jsonify(ok=True)
        return redirect(url_for('printer_access.page'))
    return render_template('printer_access.html', csrf=token)
