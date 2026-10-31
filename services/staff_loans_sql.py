"""Immutable loan principal and transactional repayments through Supabase."""
from flask import abort, jsonify, request

from services import agent_sql


def actor(management=False):
    from login import get_current_identity
    user=get_current_identity()
    if not user.get('is_authenticated'):abort(401)
    if user['role'] not in {'agent','manager','hr','admin','executive'}:abort(403)
    if management and user['role'] not in {'hr','admin','executive'} and not (user['role']=='manager' and (request.path.startswith('/hr/') or request.headers.get('X-Manager-Suite')=='hr')):
        abort(403)
    return user


def workspace(own=None,employee=None,manual=False):
    user=actor()
    if own is None:
        own=request.path.endswith('/mine') or (user['role'] not in {'hr','admin','executive'} and request.headers.get('X-Manager-Suite')!='hr')
    return agent_sql.rpc('staff_loan_workspace',dict(p_actor=user['user_id'],p_own=own,p_employee=employee,p_manual=manual))


def listing():
    return jsonify(workspace(employee=request.args.get('employee_id'),manual=request.args.get('manual')=='true'))


def employees():
    actor(True)
    return jsonify(employees=workspace(own=False)['employees'])


def mutation(loan_id=None):
    user=actor(True)
    data=request.get_json(silent=True) or {}
    if not isinstance(data,dict):abort(400)
    from hr_backend.staff_loans import money, text, day
    key=request.headers.get('Idempotency-Key') or data.get('request_id') or data.get('request_key')
    if not isinstance(key,str) or not 8<=len(key)<=200:abort(400,description='A request key is required.')
    if loan_id:
        clean=dict(loan_id=loan_id,amount_cents=money(data.get('amount')),date=day(data.get('date')),
            method=data.get('method'),reference=text(data.get('reference',''),'Reference',True,200),
            notes=text(data.get('notes',''),'Notes',False,1000))
    else:
        clean=dict(employee_id=data.get('employee_id'),manual=data.get('manual') is True,staff=data.get('staff') or {},
            total_cents=money(data.get('total')),company_cents=money(data.get('company',0)),kind=data.get('kind'),
            reason=text(data.get('reason',''),'Reason',True),issued_date=day(data.get('issued_date')),due_date=day(data.get('due_date')))
    result=agent_sql.rpc('staff_loan_mutation',dict(p_actor=user['user_id'],p_operation='payment' if loan_id else 'create',p_request_key=key,p_data=clean))
    # Include manual staff as well; RPC scope independently checks the manager branch.
    result_rows=workspace(own=False)['loans']
    saved=next((row for row in result_rows if row['id']==result['loan_id']),None)
    if saved is None:abort(404)
    return jsonify(loan=saved),200 if loan_id else 201
