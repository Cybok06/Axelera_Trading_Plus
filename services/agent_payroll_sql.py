"""Read only, approved payroll for the authenticated agent."""
from datetime import date

from flask import abort, jsonify, render_template, request

from services.agent_auxiliary_sql import table
from services.agent_reports_sql import identity, page_number
from services import auth_store


def month_value(raw):
    try:
        value = date.fromisoformat(raw+'-01')
        if len(raw)!=7:
            raise ValueError
        return value.isoformat()
    except (TypeError, ValueError):
        abort(400,description='Use a payroll month in YYYY-MM format.')


def approved():
    return table('employee_payroll_entries').select('*').eq('employee_id',identity()['user_id']).in_('status',['Approved','Paid'])


def item(row):
    return {**{key:row[key] for key in ('base_salary','commission','bonus','allowance','other_pay','gross_pay',
            'deduction_amount','net_pay','deduction_reason','manager_note','hr_note','deductions','adjustments','manager_amount','hr_amount')},
            'agent_id':row['employee_id'],'status':row['status'],'approved_at':row['approved_at'],
            'gross_final':row['gross_pay'],'net_final':row['net_pay'],
            'item_deductions_total':sum(d['amount'] for d in row['deductions'])}


def home():
    user=auth_store.find_user(identity()['user_id'])
    if not user:
        abort(404)
    return render_template('agent_pages/agent_payroll.html',agent_name=user['name'],today_iso=date.today().isoformat())


def months():
    rows=approved().order('payroll_month',desc=True).range((page_number()-1)*120,page_number()*120-1).execute().data
    return jsonify(ok=True,months=[row['payroll_month'][:7] for row in rows])


def monthly(month):
    rows=approved().eq('payroll_month',month_value(month)).limit(1).execute().data
    if not rows:
        return jsonify(ok=True,found=False,message='No approved payroll for this month yet.')
    row=rows[0]
    return jsonify(ok=True,found=True,payroll=dict(id=row['_id'],payroll_month=row['payroll_month'][:7],status=row['status'],
        updated_at=row['updated_at'],hr_action_at=row['approved_at'],hr_comment=row['hr_note'],
        global_deductions=row['global_deductions'],item=item(row)))


def history():
    rows=approved().order('payroll_month',desc=True).range((page_number()-1)*60,page_number()*60-1).execute().data
    return jsonify(ok=True,rows=[dict(id=row['_id'],payroll_month=row['payroll_month'][:7],status=row['status'],
        gross_final=row['gross_pay'],net_final=row['net_pay'],updated_at=row['updated_at']) for row in rows])


def deductions():
    query=table('employee_payroll_deductions').select('*').eq('employee_id',identity()['user_id'])
    if request.args.get('month'):
        query=query.eq('month',month_value(request.args['month']))
    rows=query.order('created_at',desc=True).order('_id').range((page_number()-1)*100,page_number()*100-1).execute().data
    return jsonify(ok=True,rows=[dict(row,id=row['_id'],month=row['month'][:7]) for row in rows])


def wages():
    rows=table('employee_wages_tips').select('*').eq('employee_id',identity()['user_id']).order('date',desc=True).order('_id').range((page_number()-1)*100,page_number()*100-1).execute().data
    return jsonify(ok=True,items=[dict(row,id=row['_id']) for row in rows])
