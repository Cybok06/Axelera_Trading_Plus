"""Ownership-scoped SQL reads for the agent account, tasks and delivery queue."""
from datetime import datetime
from math import ceil
from datetime import timezone

from flask import abort, g, jsonify, render_template, request

from services import agent_sql as store


def summary(uid=None,start=None,end=None):
    uid=uid or store.actor()['user_id']
    from login import get_current_identity
    identity=get_current_identity()
    if identity.get('role')!='agent' or identity.get('user_id')!=uid:
        abort(403)
    key=(uid,start,end)
    cache=getattr(g,'_agent_summary',{})
    if key not in cache:
        cache[key]=store.rpc('agent_account_summary',{'p_actor':uid,'p_start':start,'p_end':end})
        g._agent_summary=cache
    return cache[key]


def table(name):
    from db import get_supabase_admin
    return get_supabase_admin().table(name)


def delivery_page(agent_id,status='undelivered',page=1,per_page=30):
    if store.actor()['user_id']!=agent_id or store.actor()['role']!='agent':
        abort(403)
    status=status if status in {'all','undelivered','pending','packaging','delivering','delivered'} else 'undelivered'
    query=table('agent_packages').select('*',count='exact').eq('agent_id',agent_id)
    if status=='undelivered': query=query.neq('status','delivered')
    elif status!='all': query=query.eq('status',status)
    result=query.order('created_at',desc=True).order('_id').range((page-1)*per_page,page*per_page-1).execute()
    rows=[]
    for row in result.data:
        rows.append({**row,'submitted_at':datetime.fromisoformat(row['created_at'].replace('Z','+00:00')),
            'status_label':{'pending':'Submitted','packaging':'Packaging','delivering':'Delivering','delivered':'Delivered'}[row['status']],
            'can_deliver':row['status']=='delivering','evidence':row['metadata'].get('delivery_evidence',{})})
    return dict(rows=rows,total=result.count,undelivered_count=summary(agent_id)['deliveries_count'],
                status=status,page=page,total_pages=max(1,ceil(result.count/per_page)))


def sales_close():
    start=request.args.get('start') or None
    end=request.args.get('end') or None
    for value in (start,end):
        if value:
            try: datetime.strptime(value,'%Y-%m-%d')
            except ValueError: abort(400)
    data=summary(start=start,end=end)
    data.update(agents_count=1,range_total=f"{data['range_total']:,.2f}",today_total=f"{data['today_total']:,.2f}")
    return render_template('sales_close_agent.html',role='agent',summaries=data,start_val=start or '',end_val=end or '')


def confirm_delivery(customer_id,product_index):
    store.customer(customer_id)
    from services.sql_images import upload
    image=upload(request.files.get('delivery_photo'))
    result=store.rpc('agent_confirm_delivery',{'p_actor':store.actor()['user_id'],
        'p_customer':customer_id,'p_index':product_index,'p_evidence':image['image_url']})
    return jsonify(result)


def task_page():
    identity=store.actor()
    if identity['role']!='agent':abort(403)
    try: page=max(1,int(request.args.get('page',1)))
    except ValueError:abort(400)
    result=table('agent_tasks').select('*',count='exact').eq('agent_id',identity['user_id']).order('created_at',desc=True).range((page-1)*25,page*25-1).execute()
    ids={row['created_by'] for row in result.data if row.get('created_by')}
    people=table('users').select('_id,name').in_('_id',list(ids)).execute().data if ids else []
    names={row['_id']:row['name'] for row in people}
    customer_ids={row['customer_id'] for row in result.data if row.get('customer_id')}
    customers=table('customers').select('_id,name').in_('_id',list(customer_ids)).execute().data if customer_ids else []
    customer_names={row['_id']:row['name'] for row in customers}
    for row in result.data:
        row.update(sent_by=names.get(row.get('created_by'),'Staff'),customer_name=customer_names.get(row.get('customer_id'),''),description=row['message'])
        if row.get('due_date'):row['due_date']=datetime.strptime(row['due_date'],'%Y-%m-%d')
    return render_template('task.html',tasks=result.data,page=page,pages=max(1,ceil(result.count/25)),total=result.count)



def task_update(task_id,complete=False):
    identity=store.actor()
    if identity['role']!='agent':abort(403)
    payload=request.get_json(silent=True) or request.form
    status='completed' if complete else payload.get('status')
    if status not in {'pending','in progress','completed'}:abort(400)
    rows=table('agent_tasks').update({'status':status,'updated_at':datetime.now(timezone.utc).isoformat()}).eq('_id',task_id).eq('agent_id',identity['user_id']).execute().data
    if not rows:abort(404)
    from flask import redirect,url_for
    return redirect(url_for('agent_tasks.view_tasks'))


def todo_page():
    identity=store.actor()
    if request.method=='POST':
        from services.agent_pages_sql import request_key
        key=request_key()
        if not key or len(key)<8:abort(400,description='Request key required')
        title=request.form.get('task','').strip()
        due=request.form.get('due_date')
        try:datetime.strptime(due,'%Y-%m-%d')
        except (TypeError,ValueError):abort(400)
        if not title:abort(400)
        store.rpc('agent_support_mutation',dict(p_actor=identity['user_id'],p_operation='todo_create',
            p_request_key=key,p_data=dict(title=title,due_date=due,priority=request.form.get('priority','Normal'))))
        from flask import redirect,url_for
        return redirect(url_for('todo.todo_list'))
    from services.agent_personal_sql import fetch_all
    rows=fetch_all(lambda:table('agent_todos').select('*').eq('agent_id',identity['user_id']).order('due_date').order('_id'))
    return render_template('todo.html',tasks=[{**row,'task':row['title']} for row in rows],role=identity['role'],previous_url='/dashboard/agent')



def todo_update(task_id,delete=False):
    uid=store.actor()['user_id']
    query=table('agent_todos').delete() if delete else table('agent_todos').update({'completed':True})
    rows=query.eq('_id',task_id).eq('agent_id',uid).execute().data
    if not rows:abort(404)
    from flask import redirect,url_for
    return redirect(url_for('todo.todo_list'))
