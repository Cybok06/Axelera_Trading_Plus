"""Verified, idempotent provider payments; browser responses never credit funds."""
import hashlib
import hmac
import os
import re
from decimal import Decimal
from uuid import uuid4

import requests
from flask import abort, jsonify, request

from services import agent_sql as store


def _client():
    from db import get_supabase_admin
    return get_supabase_admin()


def secret():
    key = os.environ.get('PAYSTACK_SECRET_KEY') or os.environ.get('PAYSTACK_PRIVATE_KEY')
    if not key:
        abort(503, description='Paystack is not configured.')
    return key


def _provider(path, payload=None):
    headers = {'Authorization':'Bearer '+secret()}
    try:
        response = requests.get('https://api.paystack.co/'+path,headers=headers,timeout=(5,20)) if payload is None else requests.post('https://api.paystack.co/'+path,json=payload,headers=headers,timeout=(5,20))
        response.raise_for_status()
        result = response.json()
        if not result.get('status'):
            abort(502, description='Payment provider could not process this request.')
        return result['data']
    except (requests.RequestException, ValueError, KeyError):
        abort(502, description='Payment provider is temporarily unavailable. Retry with the same request key.')


def initiate(data):
    secret()
    customer, workspace = store.customer(data.get('customer_id'))
    uid = store.actor()['user_id']
    key = request.headers.get('Idempotency-Key') or data.get('request_key')
    if not key or not 8 <= len(key) <= 200:
        abort(400,description='Request key required')
    amount = store.money(data.get('amount'))
    phone = re.sub(r'\D','',str(data.get('momo_phone') or ''))
    if phone.startswith('233') and len(phone)==12:
        phone='0'+phone[3:]
    provider = data.get('momo_provider')
    if not re.fullmatch(r'0\d{9}',phone) or provider not in {'mtn','vod','tgo'}:
        abort(400,description='Enter a valid phone number and mobile money provider.')
    susu = data.get('is_susu')=='yes'
    purchase = None
    if not susu:
        purchase = next((p for p in workspace['purchases'] if str(p['product_index'])==str(data.get('product_id'))),None)
        if not purchase or purchase['status'] in {'closed','cancelled'}:
            abort(400,description='Invalid purchase')
        if Decimal(amount)>Decimal(str(purchase['total_price']))-Decimal(str(purchase['amount_paid'])):
            abort(400,description='Payment exceeds the remaining balance')
    client = _client()
    old = client.table('paystack_attempts').select('*').eq('actor_id',uid).eq('request_key',key).limit(1).execute().data
    if old:
        attempt = old[0]
        if attempt['customer_id'] != customer['_id'] or Decimal(str(attempt['amount'])) != Decimal(amount) or attempt['purchase_id'] != (purchase['_id'] if purchase else None):
            abort(409,description='Request key already used for a different payment')
        return status(attempt['reference'])
    reference='AXMOMO'+uuid4().hex
    attempt={'reference':reference,'actor_id':uid,'customer_id':customer['_id'],
             'purchase_id':purchase['_id'] if purchase else None,'amount':amount,
             'amount_pesewas':int(Decimal(amount)*100),'request_key':key,'payment_type':'SUSU' if susu else 'PRODUCT'}
    client.table('paystack_attempts').insert(attempt).execute()
    from services.auth_store import find_user
    email=os.environ.get('PAYSTACK_CONTACT_EMAIL') or (find_user(uid) or {}).get('email')
    if not email:
        abort(400,description='Set a payment contact email on your profile or configure PAYSTACK_CONTACT_EMAIL.')
    response=_provider('charge',{'reference':reference,'amount':attempt['amount_pesewas'],'currency':'GHS',
        'email':email,
        'mobile_money':{'phone':phone,'provider':provider}})
    return jsonify(ok=True,reference=reference,status=response.get('status','pending'),
        requires_otp=response.get('status')=='send_otp',requires_momo_authorization=True,
        display_text=response.get('display_text') or 'Approve the payment on your phone.')


def status(reference):
    uid=store.actor()['user_id']
    rows=_client().table('paystack_attempts').select('*').eq('reference',reference).eq('actor_id',uid).limit(1).execute().data
    if not rows:
        abort(404)
    verified=_provider('transaction/verify/'+reference)
    if verified.get('status')!='success':
        return jsonify(ok=True,status='pending',reference=reference,requires_momo_authorization=True)
    result=store.rpc('finalize_provider_payment',{'p_reference':reference,'p_verified':verified})
    from services.sql_receipts import saved_receipt
    result['receipt']=saved_receipt(result['payment_id'])
    return jsonify(result)


def webhook():
    supplied=request.headers.get('x-paystack-signature','')
    expected=hmac.new(secret().encode(),request.get_data(),hashlib.sha512).hexdigest()
    if not hmac.compare_digest(supplied,expected):
        abort(401)
    payload=request.get_json(silent=True) or {}
    if payload.get('event')=='charge.success':
        data=payload.get('data') or {}
        reference=data.get('reference','')
        # An independently verified response also protects against mismatched webhook payloads.
        verified=_provider('transaction/verify/'+reference)
        store.rpc('finalize_provider_payment',{'p_reference':reference,'p_verified':verified})
    return jsonify(ok=True)


def otp():
    data=request.get_json(silent=True) or request.form
    rows=_client().table('paystack_attempts').select('reference').eq('reference',data.get('reference')).eq('actor_id',store.actor()['user_id']).limit(1).execute().data
    if not rows:
        abort(404)
    if not re.fullmatch(r'\d{4,10}',str(data.get('otp') or '')):
        abort(400)
    response=_provider('charge/submit_otp',{'reference':data['reference'],'otp':data['otp']})
    if response.get('status')=='success':
        return status(data['reference'])
    return jsonify(ok=True,status='pending',reference=data['reference'],requires_momo_authorization=True)
