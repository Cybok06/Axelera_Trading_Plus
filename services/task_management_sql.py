"""Task producers share the same normalized records as agent task readers."""
from datetime import datetime
from flask import abort, jsonify, redirect, render_template, request
from services import agent_sql
from services.agent_auxiliary_sql import table
from services.agent_personal_sql import fetch_all


def actor(role):
    user=agent_sql.actor()
    if user['role']!=role:abort(403)
    return user


def recipients(role,target_role='agent'):
    user=actor(role)
    if target_role not in ({'agent'} if role=='manager' else {'agent','manager'} if role=='admin' else {'agent','manager','admin'}):abort(403)
    def query():
        q=table('users').select('_id,name,username,branch').eq('role',target_role).eq('is_active',True)
        if role=='manager':q=q.eq('manager_id',user['user_id'])
        return q.order('name').order('_id')
    return fetch_all(query)


def customers(agent_id):
    user=actor('manager')
    if agent_id=='all':return []
    if agent_id not in {p['_id'] for p in recipients('manager')}:abort(403)
    return [dict(id=c['_id'],name=c['name']) for c in fetch_all(lambda:table('customers').select('_id,name').eq('agent_id',agent_id).eq('manager_id',user['user_id']).eq('archived',False).order('name').order('_id'))]


def page(role):
    user=actor(role)
    if request.method=='POST':
        data=request.form
        key=request.headers.get('Idempotency-Key') or data.get('request_key')
        if not isinstance(key,str) or not 8<=len(key)<=200:abort(400,description='Refresh the task form before submitting.')
        agent_sql.rpc('agent_support_mutation',dict(p_actor=user['user_id'],p_operation='task_create',p_request_key=key,
            p_data=dict(recipient_id=data.get('agent_id') if role=='manager' else data.get('user_id'),
                target_role='agent' if role=='manager' else data.get('target_type'),message=data.get('message'),
                customer_id=data.get('customer_id') or None,image_url=data.get('image_url') or None)))
        return redirect(request.path)
    status=request.args.get('status','pending')
    if status not in {'pending','in progress','completed'}:abort(400)
    rows=fetch_all(lambda:table('agent_tasks').select('*').eq('created_by',user['user_id']).eq('status',status).order('created_at',desc=True).order('_id'))
    ids={r['agent_id'] for r in rows}
    names=table('users').select('_id,name,branch').in_('_id',list(ids)).execute().data if ids else []
    people={r['_id']:r for r in names}
    cids={r['customer_id'] for r in rows if r.get('customer_id')}
    crows=table('customers').select('_id,name').in_('_id',list(cids)).execute().data if cids else []
    cnames={r['_id']:r['name'] for r in crows}
    for row in rows:
        person=people.get(row['agent_id'],{})
        row.update(agent_name=person.get('name',''),target_name=person.get('name',''),branch_display=person.get('branch',''),
            customer_name=cnames.get(row.get('customer_id'),''),timestamp=datetime.fromisoformat(row['created_at'].replace('Z','+00:00')))
    context=dict(tasks=rows,current_status=status)
    if role=='manager':
        agents=recipients(role)
        context.update(agents=agents,agents_customers={})
    return render_template('task_messages.html' if role=='manager' else role+'_tasks.html',**context)


def branch(role,user_id):
    actor(role)
    if user_id=='all':return jsonify(branch='')
    from services.auth_store import find_user
    user=find_user(user_id)
    if not user:abort(404)
    return jsonify(branch=user.get('branch') or '')
