"""Flask presentation handlers backed exclusively by relational Supabase RPCs."""
from collections import defaultdict
from datetime import date, datetime
from uuid import uuid4

from flask import abort, jsonify, redirect, render_template, request, session, url_for

from services import agent_sql as store


def customers_page():
    return render_template('view_customers.html', **store.listing())


def customers_ajax():
    context = store.listing()
    return jsonify(ok=True, **context, stats={k: context[k] for k in (
        'total_customers','active_count','not_active_count','favorites_count','attends_today_count','total_collected_today')})


def customer_options():
    from services.agent_reports_sql import page_number
    data=store.workspace(page=page_number(),search=request.args.get('q','').strip()[:200])
    rows=[store.customer_document(row,data) for row in data['customers']]
    for row in rows:row['date_registered']=row['date_registered'].isoformat()
    return jsonify(results=[dict(id=row['_id'],text=row['name']+' ('+(row.get('phone_number') or '')+')',customer=row) for row in rows],
        pagination=dict(more=page_number()*30<data['total_customers']))


def register_page():
    uid = store.actor()['user_id']
    from services.activations_sql import registration_context
    activation=registration_context() if store.actor()['role'] in {'agent','manager'} else None
    return render_template('register_customer.html', agent_id=uid, today_str=date.today().isoformat(),
                           activation_mode=bool(activation), activation_info=activation)


def register_customer():
    data = request.get_json(silent=True) or request.form.to_dict()
    allowed = {key: data.get(key) for key in ('name','phone_number','location','occupation','comment','image_url')}
    lat, lng = data.get('latitude'), data.get('longitude')
    if lat or lng:
        try:
            lat, lng = float(lat), float(lng)
            if not -90 <= lat <= 90 or not -180 <= lng <= 180:
                raise ValueError
        except (TypeError, ValueError):
            abort(400, description='Invalid coordinates')
        allowed['coordinates'] = {'latitude': lat, 'longitude': lng}
    if not allowed.get('image_url') and data.get('image_upload_completed') != '1':
        abort(400,description='Upload a customer image or complete the upload attempt.')
    activation_id=data.get('activation_id')
    if activation_id:
        key=request.headers.get('Idempotency-Key') or data.get('request_key')
        if not isinstance(key,str) or not 8<=len(key)<=200:abort(400,description='A request key is required.')
        return jsonify(store.rpc('activation_mutation',dict(p_actor=store.actor()['user_id'],p_operation='customer_create',
            p_request_key=key,p_data=dict(allowed,activation_id=activation_id))))
    return jsonify(store.mutate('customer_create', allowed, data.get('request_key')))


def customer_profile(customer_id):
    customer, data = store.customer(customer_id)
    debt = sum(float(p['total_price']) for p in data['purchases'])
    paid = sum(float(p['amount_paid']) for p in data['purchases'])
    payments = data['payments']
    finances = store.rpc('agent_customer_financials',{'p_actor':store.actor()['user_id'],'p_customer':customer_id})
    return render_template('customer_profile.html', customer=customer, total_debt=debt,
        total_paid=paid, amount_left=max(0,debt-paid), default_payment_product_index=0 if customer['purchases'] else None,
        last_payment_amount=payments[0]['amount'] if payments else None,
        last_payment_date=payments[0]['date'] if payments else None,
        susu_total=finances['susu_total'], susu_withdrawn=finances['susu_withdrawn'],
        susu_left=finances['susu_total']-finances['susu_withdrawn'],has_penalties=finances['has_penalties'])


def customer_tab(customer_id, tab):
    customer, data = store.customer(customer_id)
    payments = data['payments']
    deposits = [p for p in payments if p['payment_type'] not in {'SUSU','WITHDRAWAL'}]
    from services.sql_receipts import tracking
    tracking(payments)
    susu = [p for p in payments if p['payment_type']=='SUSU']
    withdrawn = [p for p in payments if p['payment_type']=='WITHDRAWAL']
    finances = store.rpc('agent_customer_financials',{'p_actor':store.actor()['user_id'],'p_customer':customer_id})
    return render_template('partials/customer_tabs/'+tab+'.html', customer_id=customer_id,
        purchases=customer['purchases'], payments=deposits, withdrawals=withdrawn,
        susu_payments=susu, susu_withdrawals=[p for p in withdrawn if not p.get('purchase_id')], susu_total=finances['susu_total'],
        susu_withdrawn=finances['susu_withdrawn'],susu_left=finances['susu_total']-finances['susu_withdrawn'],
        penalties=finances['penalties'],showing_limit=True)


def favorite(customer_id):
    return jsonify(store.mutate('favorite', {'customer_id': customer_id}, request_key()))


def request_key():
    payload = request.get_json(silent=True) or request.form
    return request.headers.get('Idempotency-Key') or payload.get('request_key')


def customer_update(customer_id):
    data = request.get_json(silent=True) or request.form.to_dict()
    fields = {key: data[key] for key in ('name','phone_number','location','occupation','comment','image_url') if key in data}
    if 'latitude' in data or 'longitude' in data:
        try:
            lat, lng = float(data['latitude']), float(data['longitude'])
            if not -90 <= lat <= 90 or not -180 <= lng <= 180:
                raise ValueError
        except (ValueError, KeyError, TypeError):
            abort(400)
        fields['coordinates'] = {'latitude':lat,'longitude':lng}
    return jsonify(store.mutate('customer_update', {'customer_id':customer_id, **fields}, request_key()))


def history(customer_id):
    store.customer(customer_id)
    from db import get_supabase_admin
    rows = get_supabase_admin().table('customer_changes').select('*').eq('customer_id',customer_id).order('created_at',desc=True).limit(100).execute().data
    return jsonify(ok=True, history=rows, changes=rows)


def products_page():
    products = [store.product_document(row) for row in store.workspace()['products']]
    groups = defaultdict(list)
    for product in products:
        groups[product['category']].append(product)
    return render_template('products.html', categorized_products=dict(groups))


def sell_page():
    data = store.workspace(request.args.get('customer_id') or None)
    customers = [store.customer_document(row,data) for row in data['customers']]
    return render_template('sell_product.html', customers=customers,
        products=[store.product_document(row) for row in data['products']], agent_id=store.actor()['user_id'],
        is_manager=store.actor()['role']=='manager',preselect_customer_id=request.args.get('customer_id'))


def sell():
    data = request.get_json(silent=True) or {}
    if data.get('purchase_type')=='Instant Sale':
        key=request_key()
        if not key or len(key)<8:abort(400,description='Request key required')
        result=store.rpc('agent_instant_sale',{'p_actor':store.actor()['user_id'],'p_request_key':key,
            'p_data':{'name':data.get('customer_name'),'phone_number':data.get('customer_phone'),
                      'location':data.get('customer_location'),'method':data.get('payment_method'),
                      'product_id':(data.get('product') or {}).get('_id')}})
        result['redirect_url']=url_for('view.view_customer_profile',customer_id=result['customer_id'])
        return jsonify(result)
    result = store.mutate('purchase_create', {'customer_id':data.get('customer_id'),
        'product_id':(data.get('product') or {}).get('_id'),
        'end_term_months':data.get('end_term_months') or 6},request_key())
    result['payment_url'] = result['redirect_url'] = url_for('payment.add_payment',customer_id=result['customer_id'],product_index=result['product_index'])
    result['profile_url'] = url_for('view.view_customer_profile',customer_id=result['customer_id'])
    return jsonify(result)


def package_submit(customer_id,product_index):
    result = store.mutate('package_submit', {'customer_id':customer_id,'product_index':product_index},request_key())
    result.update(new_status='submitted_for_packaging',outflow_written=True)
    return jsonify(result)


def add_payment():
    if request.method=='POST':
        data = request.get_json(silent=True) or request.form.to_dict()
        if (data.get('method') or 'Cash').lower()=='momo':
            from services.paystack_sql import initiate
            return initiate(data)
        result = store.mutate('payment_create', {'customer_id':data.get('customer_id'),
            'product_index':None if data.get('is_susu')=='yes' else data.get('product_id'),
            'payment_type':'SUSU' if data.get('is_susu')=='yes' else 'PRODUCT',
            'method':'Cash','amount':store.money(data.get('amount'))},request_key())
        customer, workspace = store.customer(result['customer_id'])
        from services.sql_receipts import saved_receipt
        result['receipt'] = saved_receipt(result['payment_id'])
        return jsonify(result)
    selected = request.args.get('customer_id')
    data = store.workspace(selected)
    # Datetimes are formatted for HTML templates but serialized as ISO values for JS.
    customers = [store.customer_document(row,data) for row in data['customers']]
    for row in customers:
        row['date_registered'] = row['date_registered'].isoformat()
    from services.sql_receipts import enabled
    return render_template('add_payment.html',customers=customers,printer_enabled=enabled(store.actor()['user_id']),
        printer_csrf=session.setdefault('payment_print_csrf',uuid4().hex))


def product_paid():
    customer, data = store.customer(request.args.get('customer_id'))
    try:
        idx = int(request.args.get('product_index',''))
        purchase = next(p for p in data['purchases'] if p['product_index']==idx)
    except (ValueError,StopIteration):
        abort(404)
    return jsonify(ok=True,paid=purchase['amount_paid'],total=purchase['total_price'],left=max(0,purchase['total_price']-purchase['amount_paid']))


def all_payments():
    selected = request.args.get('date') or date.today().isoformat()
    try:
        date.fromisoformat(selected)
    except ValueError:
        abort(400)
    from services.agent_reports_sql import page_number
    result=store.rpc('agent_payment_listing',{'p_actor':store.actor()['user_id'],'p_date':selected,'p_page':page_number()})
    from services.sql_receipts import tracking
    for group in result['groups']:
        tracking(group['receipt_records'])
    return render_template('view_all_payments.html',payments=result['groups'],selected_date=selected,
        page=page_number(),total_pages=max(1,(result['total_customers']+29)//30))


def dashboard():
    from services.auth_store import find_user
    data = store.workspace()
    user=find_user(store.actor()['user_id'])
    from services.agent_auxiliary_sql import summary
    account=summary()
    targets=store.rpc('agent_target_progress',{'p_actor':store.actor()['user_id']})
    for target in targets:
        target['quota']={key:target[key] for key in ('product_quota','cash_quota','customer_quota')}
        target['achieved']={key:target[key] for key in ('product_achieved','cash_achieved','customer_achieved')}
        target['percents']={metric+'_pct':min(100,round(target[metric+'_achieved']/target[metric+'_quota']*100,2))
            if target[metric+'_quota'] else 0 for metric in ('product','cash','customer')}
    user.update(has_pending_tasks=account['pending_tasks']>0,pending_task_count=account['pending_tasks'])
    return render_template('dashboard_agent.html',user=user,today=date.today().isoformat(),
        account_money_total=f"{data['account_money_total']:,.2f}",today_collections=f"{data['total_collected_today']:,.2f}",
        agent_targets=targets,agent_targets_summary=targets,commission_summary={'total_commission':account['commission_total']})


def upload_customer(customer_id):
    store.customer(customer_id)
    from services.sql_images import upload
    image=upload()
    store.mutate('customer_update',{'customer_id':customer_id,'image_url':image['image_url']},request_key())
    return jsonify(image)


def customer_report(customer_id):
    from io import BytesIO
    from flask import send_file
    from reportlab.pdfgen import canvas
    customer,data=store.customer(customer_id)
    output=BytesIO()
    pdf=canvas.Canvas(output)
    pdf.setTitle('AXELERA TRADING PLUS Customer Statement')
    y=800
    for text in ['AXELERA TRADING PLUS', 'Customer Statement',customer['name'],customer.get('phone_number') or '']:
        pdf.drawString(50,y,text);y-=22
    for purchase in data['purchases']:
        if y<80: pdf.showPage();y=800
        line=f"{purchase['product_name'][:45]} | Total GHS {purchase['total_price']:.2f} | Paid GHS {purchase['amount_paid']:.2f}"
        pdf.drawString(50,y,line);y-=20
    pdf.save();output.seek(0)
    return send_file(output,mimetype='application/pdf',download_name='customer-statement.pdf')
