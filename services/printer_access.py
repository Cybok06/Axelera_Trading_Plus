"""Printer access is opt-in, with individual overrides over branch grants."""
from datetime import datetime
from db import get_supabase_admin


def user_document(user_id):
    from services.auth_store import find_user
    return find_user(str(user_id))


def agent_branch(agent):
    branch = str(agent.get('branch') or '').strip()
    if not branch and agent.get('manager_id'):
        manager = user_document(agent['manager_id']) or {}
        branch = str(manager.get('branch') or '').strip()
    return branch


def has_printer_access(user_id):
    from services.sql_receipts import enabled
    return enabled(str(user_id))


def payment_print_defaults(recorded_at, agent_id):
    enabled = has_printer_access(agent_id)
    branch = agent_branch(user_document(agent_id) or {}) if enabled else ''
    return {
        'printed': False, 'printed_at': None,
        'payment_recorded_at': recorded_at, 'print_delay_seconds': None,
        'printer_feature_enabled': enabled,
        'printer_branch': branch,
        'print_status': 'pending' if enabled else 'not_requested',
        'receipt_prints': {name: {'status': 'pending', 'printed': False,
                                'printed_at': None, 'print_delay_seconds': None}
                           for name in ('short', 'full')},
    }


def set_access(scope, target, enabled, actor):
    from flask import abort
    from login import get_current_identity
    identity = get_current_identity()
    if not identity.get('is_authenticated') or identity.get('role') != 'executive' or str(actor) != identity.get('user_id'):
        abort(403)
    from services.agent_sql import rpc
    return rpc('set_printer_access',dict(p_actor=str(actor),p_scope=scope,p_target=target,p_enabled=enabled))
