"""Atomic, at-most-once receipt dispatch. Claims are never automatically expired."""
from datetime import datetime
import secrets
from pymongo import ReturnDocument
from db import db


def owner_query(payment_id, agent_id):
    return {'_id': payment_id, 'recorded_by_agent_id': str(agent_id)}


def claim_print(payment_id, agent_id):
    token = secrets.token_urlsafe(32)
    query = dict(owner_query(payment_id, agent_id), printed=False,
                 printer_feature_enabled=True, print_status={'$in': ['pending', 'skipped', 'failed']})
    return db.payments.find_one_and_update(
        query, {'$set': {'print_status': 'printing', 'print_token': token,
                         'print_started_at': datetime.utcnow()}}, return_document=ReturnDocument.AFTER)


def finish_print(payment_id, agent_id, token, outcome):
    query = dict(owner_query(payment_id, agent_id), print_token=token)
    payment = db.payments.find_one(query)
    if not payment:
        return None
    if payment.get('printed'):
        return payment  # A lost HTTP response may safely be acknowledged again.
    now = datetime.utcnow()
    changes = {'print_status': outcome, 'print_finished_at': now}
    if outcome == 'printed':
        recorded = payment['payment_recorded_at']
        changes.update(printed=True, printed_at=now,
                       print_delay_seconds=max(0, (now - recorded).total_seconds()),
                       print_transport='web-serial-bluetooth')
    # An uncertain acknowledgement can later be completed with the same token,
    # but it can never be claimed for dispatch again.
    query.update(printed=False, print_status={'$in': ['printing', 'uncertain']})
    return db.payments.find_one_and_update(query, {'$set': changes}, return_document=ReturnDocument.AFTER)


def skip_print(payment_id, agent_id):
    query = dict(owner_query(payment_id, agent_id), printed=False,
                 printer_feature_enabled=True, print_status={'$in': ['pending', 'skipped', 'failed']})
    return db.payments.find_one_and_update(
        query, {'$set': {'print_status': 'skipped', 'print_skipped_at': datetime.utcnow()}},
        return_document=ReturnDocument.AFTER)
