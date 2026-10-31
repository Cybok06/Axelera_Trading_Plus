"""Activation membership, leader periods and customer reports through Supabase."""
from collections import defaultdict
from datetime import date, datetime, timezone
from math import isfinite

from flask import abort, g, jsonify, render_template, request

from services import agent_sql


def actor():
    from login import get_current_identity
    user=get_current_identity()
    if not user.get('is_authenticated'):abort(401)
    if user['role'] not in {'admin','agent','manager'}:abort(403)
    return user


def workspace(activation_id=None,view='',search=''):
    if activation_id:
        from uuid import UUID
        try:activation_id=str(UUID(str(activation_id)))
        except (ValueError,TypeError):abort(400,description='Invalid activation ID.')
    key=(actor()['user_id'],activation_id,view,search)
    cache=getattr(g,'_sql_activations',{})
    if key not in cache:
        cache[key]=agent_sql.rpc('activation_workspace',dict(p_actor=key[0],p_id=activation_id,p_view=view,p_search=search))
        g._sql_activations=cache
    data=cache[key]
    if activation_id and not data['activations']:abort(404)
    return data


def stamp(value):
    return datetime.fromisoformat(value.replace('Z','+00:00')) if value else None


def summary(rows):
    products=defaultdict(int);agents={};customers=[]
    for row in rows:
        products[row['products_label']]+=row['product_total']
        agent=agents.setdefault(row['registered_by'],dict(userId=row['registered_by'],name=row['agent_name'],customerCount=0,paymentTotal=0,productTotal=0))
        agent['customerCount']+=1;agent['paymentTotal']+=row['payment_total'];agent['productTotal']+=row['product_total']
        customers.append(dict(customerId=row['customer_id'],customerName=row['customer_name'],phoneNumber=row['phone_number'],
            productsLabel=row['products_label'],productTotal=row['product_total'],amountPaid=row['payment_total'],paymentTotal=row['payment_total'],
            productValue=row['product_value'],agentId=row['registered_by'],agentName=row['agent_name'],
            moneyTaken=bool(row['money_taken_at']),moneyTakenAt=row['money_taken_at'],moneyTakenById=row['money_taken_by']))
    return dict(totalCustomers=len(rows),totalAmount=sum(row['payment_total'] for row in rows),totalProducts=sum(row['product_total'] for row in rows),
        topProducts=[dict(name=name,count=count) for name,count in sorted(products.items(),key=lambda pair:-pair[1])],
        agentBreakdown=list(agents.values()),customerRows=customers,agents=[dict(userId=uid,name=row['name']) for uid,row in agents.items()])


def document(row,data):
    user=actor();uid=user['user_id'];now=datetime.now(timezone.utc)
    running=row['status']=='upcoming' and row['started_at'] and not row['ended_at']
    runtime='running' if running else 'ended' if row['ended_at'] else 'not_started'
    own=[r for r in data['customers'] if r['activation_id']==row['_id'] and r['registered_by']==uid]
    leader_rows=[r for r in data['customers'] if r['activation_id']==row['_id'] and (user['role']=='admin' or r['leader_id']==uid)]
    members=[r for r in data['people'] if r['activationId']==row['_id'] and r['status']=='approved']
    leader_summary=summary(leader_rows)
    leader_info=dict(hasLeader=bool(row['leader_id']),isLeader=row['leader_id']==uid,leaderId=row['leader_id'] or '',leaderName=row['leader_name'] or '',
        teamName='Activation Team',leaderState=runtime if row['leader_id'] else 'not_selected',ownershipActive=bool(running and row['leader_id']),
        members=members if row['member'] or row['was_leader'] or user['role']=='admin' else [],summary=leader_summary,
        viewerWasLeader=row['was_leader'],viewerLeaderSummary=dict(leaderId=uid,leaderName=user.get('name',''),history=[h for h in data['leaders'] if h['activation_id']==row['_id']],summary=leader_summary) if row['was_leader'] else None,
        viewerCustomers=[dict(id=r['customer_id'],name=r['customer_name'],phoneNumber=r['phone_number'],dateRegistered=r['date_registered'],status='Registered',paymentTotal=r['payment_total']) for r in own],
        viewerCustomerCount=len(own),viewerRecordedAmount=sum(r['payment_total'] for r in own))
    result=dict(id=row['_id'],title=row['title'],location=row['location'],activationDateTime=row['activation_at'],notes=row['notes'],status=row['status'],
        teamLeaderId=row['leader_id'] or '',teamLeaderName=row['leader_name'] or '',teamLeaderAssignedAt=row['leader_assigned_at'],
        teamLeaderLocationRequired=row['leader_location_required'],startedAt=row['started_at'],endedAt=row['ended_at'],runtimeState=runtime,
        runtimeSeconds=max(0,int(((stamp(row['ended_at']) or now)-stamp(row['started_at'])).total_seconds())) if row['started_at'] else 0,
        isToday=stamp(row['activation_at']).date()==date.today(),canStart=row['status']=='upcoming' and not row['started_at'] and stamp(row['activation_at']).date()==date.today(),
        canEnd=bool(running),createdBy=dict(id=row['created_by'],role=row['creator_role']),createdAt=row['created_at'],updatedAt=row['updated_at'],
        myRsvpStatus=row['my_status'],leaderInfo=leader_info)
    for state in ('approved','pending','rejected'):
        result[state+'Count']=sum(r['count'] for r in data['counts'] if r['activation_id']==row['_id'] and r['status']==state)
    return result


def listing():
    data=workspace(view=request.args.get('view',''),search=request.args.get('q','').strip()[:200])
    rows=data['activations']
    if request.args.get('status'):rows=[r for r in rows if r['status']==request.args['status']]
    if request.args.get('latest') in {'1','true','yes'}:rows=rows[:1]
    return jsonify(ok=True,items=[document(row,data) for row in rows])


def details(activation_id):
    data=workspace(activation_id);item=document(data['activations'][0],data)
    return jsonify(ok=True,activation=item,**{key:item[key] for key in ('approvedCount','pendingCount','rejectedCount','myRsvpStatus','leaderInfo')},
        totalResponded=sum(item[state+'Count'] for state in ('approved','pending','rejected')))


def alerts():
    data=workspace(view='upcoming');rows=data['activations']
    return jsonify(ok=True,hasUpcoming=bool(rows),pendingCount=sum(r['my_status'] in {'none','pending'} for r in rows),nextActivation=document(rows[0],data) if rows else None)


def rsvp(activation_id):
    return jsonify(ok=True,status=workspace(activation_id)['activations'][0]['my_status'])


def people(activation_id,requests=False):
    data=workspace(activation_id);uid=actor()['user_id'];row=data['activations'][0]
    if actor()['role']!='admin' and not (row['member'] or row['was_leader']):
        abort(403,description='Approved membership required to view attendees.')
    rows=data['people'];approved=[r for r in rows if r['status']=='approved'];pending=[r for r in rows if r['status']=='pending']
    if requests:
        if actor()['role']!='admin':abort(403)
        status=request.args.get('status')
        return jsonify(ok=True,items=[r for r in rows if not status or r['status']==status])
    result=dict(ok=True,approved=approved,approvedCount=len(approved))
    if actor()['role']=='admin' and request.args.get('include')=='pending':result.update(pending=pending,pendingCount=len(pending))
    return jsonify(result)


def runtime(activation_id,page=False):
    data=workspace(activation_id);row=data['activations'][0];uid=actor()['user_id']
    requested=request.args.get('leader_id')
    if actor()['role']!='admin' and (requested and requested!=uid or not(row['member'] or row['was_leader'])):abort(403)
    item=document(row,data)
    if page:
        return render_template('activations_leader_runtime.html',activation=item,role_base=actor()['role'],role_label=actor()['role'].title())
    leader_id=requested or (row['leader_id'] if actor()['role']=='admin' else uid)
    rows=[r for r in data['customers'] if (r['leader_id']==leader_id if row['was_leader'] or actor()['role']=='admin' else r['registered_by']==uid)]
    result=summary(rows)
    return jsonify(ok=True,report=dict(activation=item,kind='leader' if row['was_leader'] or actor()['role']=='admin' else 'personal',
        leaderId=leader_id or '',leaderName=row['leader_name'] or '',totals=dict(customers=result['totalCustomers'],products=result['totalProducts'],amount=result['totalAmount']),
        agentBreakdown=result['agentBreakdown'],items=result['customerRows'],agents=result['agents']))


def leader(activation_id):
    if actor()['role']!='admin':abort(403)
    data=workspace(activation_id);row=data['activations'][0];item=document(row,data)
    return jsonify(ok=True,leaderId=row['leader_id'] or '',leaderName=row['leader_name'] or '',approvedPeople=[p for p in data['people'] if p['status']=='approved'],
        members=[p for p in data['people'] if p['status']=='approved'],leaderState=item['leaderInfo']['leaderState'],ownershipActive=item['leaderInfo']['ownershipActive'],summary=item['leaderInfo']['summary'])


def locations(activation_id):
    if actor()['role']!='admin':abort(403)
    data=workspace(activation_id);row=data['activations'][0]
    points=[dict(id=p['id'],activationId=p['activation_id'],leaderId=p['leader_id'],leaderName=row['leader_name'] or '',
        latitude=p['latitude'],longitude=p['longitude'],accuracy=p['accuracy'],source=p['source'],recordedAt=p['recorded_at']) for p in data['locations']]
    return jsonify(ok=True,leaderName=row['leader_name'] or '',trackingRequired=row['leader_location_required'],latest=points[0] if points else None,items=points,locations=points)


def mutation(operation,activation_id=None,user_id=None,customer_id=None):
    user=actor();data=request.get_json(silent=True) or request.form.to_dict()
    if not isinstance(data,dict):abort(400)
    key=request.headers.get('Idempotency-Key') or data.get('request_key')
    if not isinstance(key,str) or not 8<=len(key)<=200:abort(400,description='A request key is required.')
    fields={'create':('title','location','activationDateTime','notes'),'edit':('title','location','activationDateTime','notes'),
        'leader':('leaderId',),'location':('latitude','longitude','accuracy','source')}.get(operation,())
    clean={k:data[k] for k in fields if k in data}
    if activation_id:clean['activation_id']=activation_id
    if user_id:clean['user_id']=user_id
    if customer_id:clean['customer_id']=customer_id
    if operation=='location':
        try:
            lat,lng,accuracy=(float(clean[k]) for k in ('latitude','longitude','accuracy'))
            if not all(isfinite(v) for v in (lat,lng,accuracy)) or not -90<=lat<=90 or not -180<=lng<=180 or accuracy<0:raise ValueError
        except (KeyError,ValueError,TypeError):abort(400,description='Invalid coordinates or accuracy.')
    result=agent_sql.rpc('activation_mutation',dict(p_actor=user['user_id'],p_operation=operation,p_request_key=key,p_data=clean))
    g._sql_activations={}
    if operation in {'create','edit'}:
        current=workspace(result['id']);result['activation']=document(current['activations'][0],current)
    if operation=='request':result['status']=workspace(activation_id)['activations'][0]['my_status']
    if operation=='money_taken':result.update(customerId=customer_id,moneyTaken=True)
    return jsonify(result)


def admin_page(activation_id,template):
    if actor()['role']!='admin':abort(403)
    data=workspace(activation_id)
    return render_template(template,activation=document(data['activations'][0],data))


def registration_context():
    if actor()['role'] not in {'agent','manager'}:return None
    explicit=request.args.get('activation_id')
    data=workspace(explicit,view='' if explicit else 'upcoming')
    candidates=[r for r in data['activations'] if r['member'] and r['started_at'] and not r['ended_at'] and r['status']=='upcoming']
    if explicit and not candidates:abort(403,description='Approved membership in a running activation is required.')
    if not candidates:return None
    row=candidates[0]
    return dict(id=row['_id'],title=row['title'],location=row['location'],datetime=stamp(row['activation_at']),team_name='Activation Team',
        leader_name=row['leader_name'] or '',group_state='running',started_at=stamp(row['started_at']),ended_at=None)
