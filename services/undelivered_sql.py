"""Missing-product tracking shared by agents, managers and inventory."""
from math import ceil

from flask import abort, jsonify, render_template, request

from services import agent_sql
from services.agent_auxiliary_sql import table
from services.agent_reports_sql import page_number, day

LABELS={'pending':'Undelivered','preparing':'Preparing','products_in':'Products In','delivered':'Delivered'}


def actor():
    from login import get_current_identity
    user=get_current_identity()
    if not user.get('is_authenticated'):abort(401)
    if user.get('role') not in {'agent','manager','inventory','admin','executive'}:abort(403)
    return user


def workspace(extra=None):
    filters={key:request.args[key] for key in ('status','from','to','inventory_queue','branch','manager_id') if key in request.args}
    if filters.get('status','open') not in {'open','all',*LABELS}:abort(400)
    for key in ('from','to'):
        if filters.get(key):day(filters[key])
    if extra:filters.update(extra)
    return agent_sql.rpc('undelivered_workspace',dict(p_actor=actor()['user_id'],p_filters=filters,p_page=page_number()))


def page():
    user=actor()
    return render_template('undelivered_items.html',role=user['role'],branches=workspace()['branches'])


def listing():
    data=workspace()
    for row in data['rows']:
        row['status_label']=LABELS[row['status']]
    return jsonify(ok=True,rows=data['rows'],total=data['total'],page=page_number(),pages=max(1,ceil(data['total']/30)))


def counts():
    return jsonify(ok=True,**workspace()['counts'])


def options(customer_id,product_index):
    if actor()['role']!='agent':abort(403)
    customer,data=agent_sql.customer(customer_id)
    if not any(p['product_index']==product_index for p in data['purchases']):abort(404)
    from services import auth_store
    user=auth_store.find_user(actor()['user_id'])
    manager=user.get('manager_id')
    if not manager:abort(403,description='An assigned manager is required.')
    term=request.args.get('q','').strip()[:100]
    pattern='%'+term.replace('\\','\\\\').replace('%','\\%').replace('_','\\_')+'%'
    def query():
        return table('products').select('_id,name').eq('active',True).ilike('name',pattern).order('name').order('_id')
    rows=query().is_('manager_id','null').limit(50).execute().data+query().eq('manager_id',manager).limit(50).execute().data
    rows=sorted({r['_id']:r for r in rows}.values(),key=lambda row:(row['name'],row['_id']))[:50]
    return jsonify(ok=True,products=[dict(id=row['_id'],name=row['name']) for row in rows])


def mutation(operation,record_id=None,customer_id=None,product_index=None):
    user=actor()
    data=request.get_json(silent=True) or request.form.to_dict()
    if not isinstance(data,dict):abort(400)
    key=request.headers.get('Idempotency-Key') or data.get('request_key')
    if not isinstance(key,str) or not 8<=len(key)<=200:abort(400,description='A request key is required.')
    if operation=='create':
        if user['role']!='agent':abort(403)
        clean={k:data.get(k,default) for k,default in [('components',[]),('manual_items',[]),('note',''),('expected_delivery_date','')]}
        clean.update(customer_id=customer_id,product_index=product_index)
    else:
        clean=dict(id=record_id)
        if 'version' in data:clean['version']=data['version']
        if operation in {'inventory_update','status'}:
            clean.update(status='delivered' if request.path.endswith('/mark_delivered') else data.get('status'),reason=data.get('reason',''))
        if operation=='inventory_update' and 'version' not in data:abort(400,description='Record version required.')
        if operation=='status' and clean['status']=='delivered' and user['role']=='agent':
            current=workspace(dict(id=record_id,status='all'))
            if not current['rows']:abort(404)
            if current['rows'][0]['status']=='delivered':return jsonify(ok=True,message='Already delivered.')
            from services.sql_images import upload
            clean['evidence_url']=upload(request.files.get('delivery_photo'))['image_url']
    return jsonify(agent_sql.rpc('undelivered_mutation',dict(p_actor=user['user_id'],p_operation=operation,p_request_key=key,p_data=clean)))
