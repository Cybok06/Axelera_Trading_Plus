"""Printed-card allocation and agent consumption using native SQL transactions."""
from flask import abort, jsonify, request

from services import agent_sql


def actor():
    user=agent_sql.actor()
    if user['role'] not in {'agent','manager','executive'}:
        abort(403)
    return user


def overview():
    user=actor()
    data=agent_sql.rpc('product_card_workspace',{'p_actor':user['user_id']})
    cards=[];details={}
    for card in data['cards']:
        balances=[b for b in data['balances'] if b['product_id']==card['product_id']]
        own=next((b for b in balances if b['holder_id']==user['user_id']),None)
        if user['role']=='agent':
            if own:
                cards.append(dict(card,available_qty=own['available_qty'],received_qty=own['received_qty'],
                    sold_qty=own['consumed_qty'],last_used_at=own['last_used_at']))
            continue
        managers=[]
        for balance in balances:
            if balance['holder_role']!='manager':continue
            agents=[dict(agent_id=b['holder_id'],agent_name=b['holder_name'],branch=b['branch'],
                available_qty=b['available_qty'],received_qty=b['received_qty'],sold_qty=b['consumed_qty'])
                for b in balances if b['holder_role']=='agent' and b['manager_id']==balance['holder_id']]
            managers.append(dict(manager_id=balance['holder_id'],manager_name=balance['holder_name'],branch=balance['branch'],
                available_qty=balance['available_qty'],received_qty=balance['received_qty'],
                transferred_out_qty=balance['transferred_out_qty'],distributed_qty=balance['transferred_out_qty'],agents=agents))
        details[card['product_id']]=managers
        card.update(manager_total=sum(b['available_qty'] for b in balances if b['holder_role']=='manager'),
            agent_total=sum(b['available_qty'] for b in balances if b['holder_role']=='agent'),
            sold_total=sum(b['consumed_qty'] for b in balances if b['holder_role']=='agent'))
        card['network_total']=card['executive_available_qty']+card['manager_total']+card['agent_total']
        if user['role']=='manager':
            if not own:continue
            card.update(manager_available_qty=own['available_qty'],manager_received_qty=own['received_qty'],
                manager_distributed_qty=own['transferred_out_qty'],agents=next((m['agents'] for m in managers if m['manager_id']==user['user_id']),[]))
        cards.append(card)
    result=dict(ok=True,cards=cards)
    if user['role']=='executive':
        result.update(details=details,managers=[p for p in data['people'] if p['role']=='manager'],
            product_options=data['product_options'],activity=[dict(e,type=e['event_type'],qty=e['quantity']) for e in data['events']])
    elif user['role']=='manager':
        result['agents']=[p for p in data['people'] if p['role']=='agent']
    return result


def mutation(operation):
    payload=request.get_json(silent=True) or request.form.to_dict()
    if not isinstance(payload,dict):abort(400)
    user=actor()
    key=request.headers.get('Idempotency-Key') or payload.get('request_key')
    if not isinstance(key,str) or not 8<=len(key)<=200:abort(400,description='A request key is required.')
    raw=payload.get('qty_used',1) if operation=='consume' else payload.get('qty')
    try:
        if isinstance(raw,bool) or str(int(raw))!=str(raw) or not 0<=int(raw)<=1000000:
            raise ValueError
    except (ValueError,TypeError):abort(400,description='Use a whole card quantity from 0 to 1000000.')
    data=dict(product_id=payload.get('product_id'),qty=int(raw),note=payload.get('note',''))
    if operation=='transfer':
        data['recipient_id']=payload.get('manager_id') if user['role']=='executive' else payload.get('agent_id')
    return jsonify(agent_sql.rpc('product_card_mutation',dict(p_actor=user['user_id'],p_operation=operation,p_request_key=key,p_data=data)))


def tracker_data():
    if actor()['role']!='agent':abort(403)
    result=overview()
    products=[]
    for card in result['cards']:
        given=card['received_qty'];sold=card['sold_qty']
        products.append(dict(product_id=card['product_id'],product_name=card['product_name'],given=given,sold=sold,
            left=card['available_qty'],progress_pct=min(200,round(100*sold/given,2)) if given else 0))
    return jsonify(ok=True,products=products)
