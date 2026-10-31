"""Manager payroll drafts and HR publication to the agent payroll tables."""
from datetime import date
from decimal import Decimal, InvalidOperation
from flask import abort, jsonify, render_template, request
from services import agent_sql, auth_store
from services.agent_payroll_sql import month_value


def actor(review=False):
    from login import get_current_identity
    user=get_current_identity()
    if not user.get('is_authenticated'):abort(401)
    if user['role'] not in ({'hr','admin','executive'} if review else {'manager'}):abort(403)
    return user


def workspace(month=None,payroll_id=None,review=False):
    return agent_sql.rpc('agent_payroll_batches',dict(p_actor=actor(review)['user_id'],
        p_month=month_value(month) if month else None,p_id=payroll_id))


def totals(items):
    gross=sum(i['gross_pay'] for i in items);deductions=sum(i['deduction_amount'] for i in items);net=sum(i['net_pay'] for i in items)
    return dict(agent_count=len(items),submitted_total=gross,final_total=gross,net_final_total=net,
        total_gross_pay=gross,total_deductions=deductions,total_net_pay=net,edited_count=sum(bool(i['hr_note']) for i in items))


def card(batch):
    result=dict(batch,payroll_month=batch['month'][:7],month=batch['month'][:7],month_label=batch['month'][:7],
        totals=totals(batch['items']),total_agents=len(batch['items']))
    result.update(total_gross_pay=result['totals']['total_gross_pay'],total_deductions=result['totals']['total_deductions'],
        total_net_pay=result['totals']['total_net_pay'],total_payroll=result['totals']['total_net_pay'])
    return result


def home():
    user=auth_store.find_user(actor()['user_id'])
    return render_template('manager_payroll.html',manager_name=user['name'],manager_id=user['_id'],today_iso=date.today().isoformat())


def monthly(month):
    data=workspace(month);batch=data['batches'][0] if data['batches'] else None
    previous={i['agent_id']:i for i in batch['items']} if batch else {}
    rows=[]
    for user in data['agents']:
        rows.append(previous.get(user['_id']) or dict(agent_id=user['_id'],agent_name=user['name'],branch_name=user.get('branch') or '',
            **{k:0 for k in ('base_salary','commission','bonus','allowance','other_pay','tips_amount','gross_pay','deduction_amount','net_pay')},
            deduction_reason='',manager_note='',hr_note='',status='Draft',approved_at=None))
    return jsonify(ok=True,month=month,month_label=month,rows=rows,editable=not batch or batch['status'] in {'Draft','Rejected','Sent Back'},
        payroll=card(batch) if batch else dict(id=None,status='Draft',payroll_month=month,totals=totals([]),hr_comment=''))


def history():
    return jsonify(ok=True,rows=[card(b) for b in workspace()['batches']])


def details(payroll_id,review=False):
    data=workspace(payroll_id=payroll_id,review=review)
    if not data['batches']:abort(404)
    return jsonify(ok=True,payroll=card(data['batches'][0]))


def count(review=False):
    states={'Pending HR Review','Submitted','Under Review'} if review else {'Draft','Rejected','Sent Back'}
    return jsonify(ok=True,count=sum(b['status'] in states for b in workspace(review=review)['batches']))


def submissions():
    month=request.args.get('month') or date.today().isoformat()[:7]
    rows=[card(b) for b in workspace(month,review=True)['batches']]
    state=request.args.get('status','All');branch=request.args.get('branch','').lower();term=request.args.get('q','').lower()
    rows=[r for r in rows if (state=='All' or r['status']==state) and branch in (r['branch_name'] or '').lower()
        and term in (r['manager_name']+' '+(r['branch_name'] or '')+' '+r['status']).lower()]
    return jsonify(ok=True,month=month,rows=rows,branches=sorted({r['branch_name'] for r in rows if r['branch_name']}),
        summary=dict(managers=len(rows),agents=sum(r['total_agents'] for r in rows),gross=sum(r['total_gross_pay'] for r in rows),
            deductions=sum(r['total_deductions'] for r in rows),net=sum(r['total_net_pay'] for r in rows)))


def mutation(operation):
    review=operation.startswith('review_');user=actor(review)
    raw=request.get_json(silent=True) or {}
    if not isinstance(raw,dict):abort(400)
    key=request.headers.get('Idempotency-Key') or raw.get('request_key')
    if not isinstance(key,str) or not 8<=len(key)<=200:abort(400,description='Refresh the payroll form before submitting.')
    fields={'save':('items',),'submit':(),'review_save':('items',),'review_item':('agent_id','action','hr_note'),'review_batch':('action','comment')}
    clean={k:raw[k] for k in fields[operation] if k in raw}
    if review:clean['payroll_id']=raw.get('payroll_id')
    else:clean['month']=month_value(raw.get('month',''))
    if 'items' in clean:
        if not isinstance(clean['items'],list):abort(400)
        money_fields=('tips_amount','deduction_amount') if review else ('base_salary','commission','bonus','allowance','other_pay')
        clean['items']=[{k:row[k] for k in ('agent_id',*money_fields,'deduction_reason','manager_note','hr_note') if k in row} for row in clean['items'] if isinstance(row,dict)]
        for row in clean['items']:
            for field in money_fields:
                try:
                    value=Decimal(str(row.get(field) or 0))
                    if not value.is_finite() or value<0 or value!=value.quantize(Decimal('.01')):raise ValueError
                    row[field]=format(value,'.2f')
                except (InvalidOperation,ValueError):abort(400,description='Payroll amounts must be non-negative amounts with at most two decimal places.')
    result=agent_sql.rpc('agent_payroll_management',dict(p_actor=user['user_id'],p_operation=operation,p_request_key=key,p_data=clean))
    data=workspace(payroll_id=result['payroll_id'],review=review)
    if data['batches']:result['totals']=totals(data['batches'][0]['items'])
    return jsonify(result)
