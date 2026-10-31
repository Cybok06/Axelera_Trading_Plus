"""Inventory catalog, warehouse balances and dispatch through PostgreSQL."""
from flask import abort, request

from services.agent_sql import rpc


def actor():
    from login import get_current_identity
    identity=get_current_identity()
    if not identity.get('is_authenticated'):
        abort(401)
    if identity.get('role') not in {'inventory','executive','admin'}:
        abort(403)
    return identity


def workspace(product_id=None):
    try:
        page=1 if product_id else max(1,int(request.args.get('page',1)))
    except ValueError:
        abort(400)
    return rpc('inventory_workspace',{'p_actor':actor()['user_id'],'p_page':page,
        'p_search':request.args.get('search','').strip(),'p_product':product_id})


def mutate(operation,data):
    key=request.headers.get('Idempotency-Key') or data.pop('request_key',None)
    if not key or not 8<=len(key)<=200:
        abort(400,description='An Idempotency-Key is required for stock changes.')
    return rpc('inventory_mutation',{'p_actor':actor()['user_id'],'p_operation':operation,
        'p_request_key':key,'p_data':data})


def product_document(row):
    entries=[]
    for entry in row['entries']:
        entries.append({**entry,'locationId':entry['location_id'],'locationName':entry['location_name'],
            'locationCode':entry['location_code'],'costPrice':float(entry['unit_cost']),
            'sellingPrice':float(row['cash_price']),'installmentPrice':float(row['installment_price']),
            'wholesalePrice':float(row['wholesale_price'])})
    total=float(row['total_stock']); reserved=float(row['reserved'])
    locations=[dict(id=entry['location_id'],branch=entry['branch'],name=entry['location_name'],
        code=entry['location_code'],productStock=entry['quantity'],stockUnits=entry['quantity'],
        capacity=0,utilizationPct=0,status='active',latestCostPrice=entry['costPrice'],
        type='room',responsibleUser='',locationTotalStock=entry.get('location_stock',entry['quantity']),latestExpiryDate='') for entry in entries]
    return {**row,'id':row['_id'],'image':row.get('image_url') or '', 'totalStock':total,'quantity':total,
        'available':total-reserved,'reserved':reserved,'safeAvailable':total-reserved,
        'reorderPoint':row['reorder_point'],'reorderQuantity':20,'unitCost':entries[-1]['costPrice'] if entries else 0,
        'sellingPrice':float(row['cash_price']), 'status':'warning' if total-reserved<=row['reorder_point'] else 'good',
        'branches':sorted({entry['branch'] for entry in entries}),'entries':entries,'locations':locations,
        'createdAt':row['created_at'],'lastRestocked':max((entry['updated_at'] for entry in entries),default=''),
        'forecastDemand':None,'movementHistory':[]}


def distribution(data):
    branches={}
    for loc in data['locations']:
        branches.setdefault(loc['branch'],[]).append({'id':loc['_id'],**loc,'branchId':loc['branch'],
            'stockUnits':loc.get('stock_units',0),'capacity':0,'status':'active','type':'room','notes':''})
    return dict(branches=[{'name':branch} for branch in sorted(branches)],locations=branches)


def products_payload():
    data=workspace()
    dist=distribution(data)
    return dict(ok=True,products=[product_document(row) for row in data['products']],
        total=data['total'],page=data['page'],per_page=data['per_page'],
        branches=[b['name'] for b in dist['branches']],locations=dist['locations'])


def catalog_mutation(product_id=None,delete=False):
    payload=request.get_json(silent=True) or {}
    data={key:payload[key] for key in ('name','category','brand','sku','description') if key in payload}
    mapping={'imageUrl':'image_url','sellingPrice':'cash_price','installmentPrice':'installment_price',
             'wholesalePrice':'wholesale_price','reorderPoint':'reorder_point'}
    data.update({column:payload[key] for key,column in mapping.items() if key in payload})
    if product_id:
        data['product_id']=product_id
    else:
        data['installment_price']=data.get('installment_price',data.get('cash_price',0))
    # Initial stock must be committed in the same transaction as catalog creation.
    if payload.get('stockAssignments'):
        data['stock_assignments']=payload['stockAssignments']
        data['unit_cost']=payload.get('costPrice',0)
        data['quantity']=payload.get('quantity',0)
    return mutate('product_delete' if delete else 'product_update' if product_id else 'product_create',data)


def stock_update():
    payload=request.get_json(silent=True) or {}
    lines=payload.get('lines') or payload.get('products') or payload.get('updates') or []
    result=mutate('stock_adjust',{'location_id':payload.get('locationId') or payload.get('location_id'),
        'reason':payload.get('reason') or payload.get('note'),
        'lines':[{'product_id':line.get('product_id') or line.get('productId'),
                  'quantity_change':line.get('quantity_change',line.get('quantity',
                      (-1 if line.get('updateType')=='subtract' else 1)*float(line.get('quantityChanged',0)))),
                  'unit_cost':line.get('unit_cost',line.get('costPrice'))} for line in lines]})
    session=result['session']
    updates=session['updates']
    for item in updates:
        item['id']=item['productId']
        item['currentQuantity']=item['previousQuantity']
    session.update(sessionNumber=session['id'],warehouse=session['locationName'],warehouseCode='',
        createdBy=actor()['name'],closedAt=session['createdAt'],summary={
            'totalProductsUpdated':len(updates),
            'totalQuantityAdded':sum(item['quantityChanged'] for item in updates if item['updateType']=='add'),
            'totalQuantitySubtracted':sum(item['quantityChanged'] for item in updates if item['updateType']=='subtract'),
            'netQuantityChange':sum(item['newQuantity']-item['previousQuantity'] for item in updates),
            'totalValueImpact':sum(item.get('valueImpact',0) for item in updates)})
    return result


def stock_bootstrap():
    data=workspace()
    location=request.args.get('locationId')
    rows=[product_document(row) for row in data['products']]
    if location:
        if location not in {loc['_id'] for loc in data['locations']}:abort(403)
        for row in rows:
            entry=next((entry for entry in row['entries'] if entry['location_id']==location),None)
            row['quantity']=entry['quantity'] if entry else 0
            row['unitCost']=entry['costPrice'] if entry else 0
    return dict(ok=True,**distribution(data),products=rows)


def package_transition(package_id):
    payload=request.get_json(silent=True) or {}
    return mutate('package_transition',{'package_id':package_id,'status':payload.get('status'),
        'location_id':payload.get('locationId') or payload.get('location_id')})
