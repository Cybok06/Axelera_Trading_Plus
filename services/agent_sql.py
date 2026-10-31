"""Native SQL persistence and presentation mapping for agent business workflows."""
from datetime import date, datetime
from decimal import Decimal, InvalidOperation

from flask import abort, g, request
from postgrest.exceptions import APIError


def actor():
    from login import get_current_identity
    identity = get_current_identity()
    if not identity.get('is_authenticated'):
        abort(401)
    if identity.get('role') not in {'agent', 'manager', 'executive', 'admin'}:
        abort(403)
    return identity


def rpc(name, params):
    from db import get_supabase_admin
    try:
        return get_supabase_admin().rpc(name, params).execute().data
    except APIError as error:
        if error.code == '42501':
            abort(403, description='This record is not accessible to your account.')
        if error.code in {'23505', '23503', '23514', '23502', 'P0001', '22003', '22P02', '22007', '22008', '22023'}:
            abort(409 if error.code == '23505' else 400, description=error.message)
        raise


def workspace(customer_id=None, page=1, search='', selected_date=None, status='all', stage='all'):
    uid = actor()['user_id']
    cache = getattr(g, '_agent_sql', {})
    key = (uid, customer_id, page, search, selected_date, status, stage)
    if key not in cache:
        cache[key] = rpc('agent_workspace', {
            'p_actor': uid, 'p_customer': customer_id, 'p_page': page,
            'p_search': search, 'p_date': selected_date, 'p_status': status, 'p_stage': stage,
        })
        g._agent_sql = cache
    return cache[key]


def mutate(operation, data, key=None):
    key = key or request.headers.get('Idempotency-Key') or request.form.get('request_key') or data.pop('request_key', None)
    if not key or not 8 <= len(key) <= 200:
        abort(400, description='A request_key or Idempotency-Key is required. Refresh the page and try again.')
    result = rpc('agent_mutation', {'p_actor': actor()['user_id'], 'p_operation': operation,
                                  'p_request_key': key, 'p_data': data})
    g._agent_sql = {}
    return result


def money(raw):
    try:
        amount = Decimal(str(raw))
        if not amount.is_finite() or amount <= 0 or amount != amount.quantize(Decimal('.01')):
            raise ValueError
        return format(amount, '.2f')
    except (InvalidOperation, ValueError, TypeError):
        abort(400, description='Enter a positive amount with at most two decimal places.')


def product_document(row):
    return {**row, 'price': float(row['installment_price']), 'total': float(row['installment_price']),
            'product_type': row['category'], 'quantity': 1}


def customer_document(row, data):
    doc = {**row, '_id': str(row['_id']), 'date_registered': datetime.fromisoformat(row['date_registered'].replace('Z', '+00:00'))}
    purchases = []
    for purchase in data['purchases']:
        if purchase['customer_id'] != row['_id']:
            continue
        paid, total = float(purchase['amount_paid']), float(purchase['total_price'])
        package=next((p for p in data['packages'] if p['purchase_id']==purchase['_id']),None)
        product=next((p for p in data['products'] if p['_id']==purchase['product_id']),{})
        status=package['status'] if package else purchase['status']
        if status=='pending' and package:status='submitted_for_packaging'
        purchases.append({**purchase, 'amount_paid': paid, 'amount_left': max(0, total-paid),
            'can_submit': paid >= total and not package and purchase['status'] not in {'closed', 'delivered'},
            'product': {'_id': purchase['product_id'], 'name': purchase['product_name'],
                        'price': float(purchase['unit_price']), 'quantity': float(purchase['quantity']),
                        'total': total, 'status': status,'image_url':product.get('image_url') or ''},
            'end_term_months': purchase.get('metadata',{}).get('end_term_months',6),
            'progress': min(100,round(100*paid/total,2)) if total else 100,'components_catalog': []})
    doc['purchases'] = purchases
    doc['is_favorite'] = row['_id'] in data['favorites']
    return doc


def customer(customer_id):
    data = workspace(customer_id)
    if not data['customers']:
        abort(404)
    return customer_document(data['customers'][0], data), data


def listing():
    try:
        page = max(1, int(request.args.get('page', 1)))
    except ValueError:
        abort(400, description='Invalid page number')
    data = workspace(page=page, search=request.args.get('search', '').strip(), status=request.args.get('status','all'), stage=request.args.get('stage','all'))
    rows = [customer_document(row, data) for row in data['customers']]
    for row in rows:
        row['status'] = 'Active' if row['last_payment_date'] else 'No Payment'
        row['last_payment_date'] = row['last_payment_date'] or 'N/A'
    return dict(customers=rows, page=page, has_prev=page > 1, has_next=page*30 < data['total_customers'],
                **data['stats'], search_query=request.args.get('search', ''),
                status_filter=request.args.get('status', 'all'), stage_filter=request.args.get('stage', 'all'))


def receipt(payment, customer_doc, user):
    return dict(payment_id=payment['_id'], document_id=payment['_id'], receipt_number='AX-'+payment['_id'].upper(),
                date=date.fromisoformat(payment['date']).strftime('%d/%m/%Y'), time=payment['created_at'][11:19],
                agent=user.get('name', ''), agent_id=payment.get('recorded_by_agent_id'),
                customer=customer_doc['name'], customer_id=customer_doc['_id'], phone=customer_doc.get('phone_number', ''),
                description=payment.get('product_name') or payment['payment_type'], method=payment['method'],
                amount=f"{float(payment['amount']):.2f}", printer_enabled=False,
                printed=False, print_status='not_requested', receipt_prints={}, susu_mode=payment['payment_type']=='SUSU')
