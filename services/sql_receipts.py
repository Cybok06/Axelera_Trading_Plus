"""Durable receipt claims; one dispatch for each saved payment and format."""
import hmac
import secrets
from datetime import datetime, timezone

from flask import abort, jsonify, request, session

from services import agent_sql as store


def enabled(uid):
    from db import get_supabase_admin
    return get_supabase_admin().rpc('printer_enabled',{'p_actor':str(uid)}).execute().data is True


def tracking(payments):
    from db import get_supabase_admin
    ids=[p['_id'] for p in payments]
    rows=get_supabase_admin().table('receipt_print_status').select('*').in_('payment_id',ids).execute().data if ids else []
    status={}
    for row in rows:
        status.setdefault(row['payment_id'],{})[row['format']]={
            'status':row['status'],'printed':row['status']=='printed','printed_at':row['printed_at']}
    for payment in payments:
        formats={name:dict(status='pending',printed=False,printed_at=None) for name in ('short','full')}
        formats.update(status.get(payment['_id'],{}))
        payment.update(receipt_prints=formats,printed=any(row['printed'] for row in formats.values()),
                       print_status='printed' if any(row['printed'] for row in formats.values()) else 'pending',
                       payment_recorded_at=payment['created_at'])
    return payments


def saved_receipt(payment_id):
    from db import get_supabase_admin
    uid=store.actor()['user_id']
    rows=get_supabase_admin().table('payments').select('*').eq('_id',payment_id).eq('recorded_by_agent_id',uid).limit(1).execute().data
    if not rows:
        abort(404)
    payment=tracking(rows)[0]
    customer,data=store.customer(payment['customer_id'])
    from services.auth_store import find_user
    receipt=store.receipt(payment,customer,find_user(uid))
    receipt.update(printer_enabled=enabled(uid),receipt_prints=payment['receipt_prints'],
        printed=payment['printed'],print_status=payment['print_status'])
    purchase=next((p for p in data['purchases'] if p['_id']==payment.get('purchase_id')),None)
    if purchase:
        receipt.update(product_total=purchase['total_price'],total_paid=purchase['amount_paid'],
            previously_paid=purchase['amount_paid']-payment['amount'],amount_left=max(0,purchase['total_price']-purchase['amount_paid']))
    return receipt


def print_action(payment_id,action):
    expected=session.get('payment_print_csrf','')
    if not expected or not hmac.compare_digest(expected,request.headers.get('X-Printer-CSRF','')):
        abort(403)
    payload=request.get_json(silent=True) or {}
    token=secrets.token_urlsafe(32) if action=='claim' else payload.get('token','')
    store.rpc('receipt_print_action',{'p_actor':store.actor()['user_id'],'p_payment':payment_id,
        'p_format':payload.get('format','short'),'p_action':action,'p_token':token,'p_outcome':payload.get('outcome')})
    result=dict(ok=True,receipt=saved_receipt(payment_id))
    if action=='claim':result['token']=token
    return jsonify(result)


def pending():
    from db import get_supabase_admin
    uid=store.actor()['user_id']
    if not enabled(uid):abort(403)
    result=store.rpc('agent_pending_receipts',dict(p_actor=uid))
    receipts=[saved_receipt(payment_id) for payment_id in result['ids']]
    return jsonify(ok=True,count=result['count'],receipts=receipts)
