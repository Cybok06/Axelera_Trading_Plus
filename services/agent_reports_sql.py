"""Agent reports and assigned complaints using native Supabase queries."""
import csv
from datetime import date, datetime, timedelta
from io import StringIO
from math import ceil

from flask import abort, g, jsonify, render_template, request, Response

from services import agent_sql as store


def identity():
    user = store.actor()
    if user['role'] != 'agent':
        abort(403)
    return user


def day(value, default=None):
    if not value:
        return default or date.today()
    try:
        return date.fromisoformat(value)
    except (ValueError, TypeError):
        abort(400, description='Use dates in YYYY-MM-DD format.')


def period():
    today = date.today()
    mode = request.args.get('range', 'month')
    start = today.replace(day=1)
    if mode == 'today':
        start = today
    elif mode == 'week':
        start = today - timedelta(days=today.weekday())
    elif mode == 'custom':
        start = day(request.args.get('start'), start)
    end = day(request.args.get('end'), today) if mode == 'custom' else today
    if end < start or (end-start).days > 3660:
        abort(400, description='Invalid date range.')
    return dict(mode=mode, start=start.isoformat(), end=end.isoformat(),
                days=(end-start).days+1, label={'today':'Today','week':'This Week','month':'This Month','custom':'Custom Range'}.get(mode,'This Month'))


def page_number():
    try:
        value = int(request.args.get('page', 1))
        if not 1 <= value <= 100000:
            raise ValueError
        return value
    except ValueError:
        abort(400)


def snapshot(start=None, end=None):
    uid = identity()['user_id']
    today = date.today()
    start, end = start or today.replace(day=1).isoformat(), end or today.isoformat()
    key = (uid, start, end, page_number())
    cache = getattr(g, '_agent_reports', {})
    if key not in cache:
        cache[key] = store.rpc('agent_reporting', dict(p_actor=uid,p_start=start,p_end=end,p_page=key[-1]))
        g._agent_reports = cache
    return cache[key]


def report(download=False):
    data = snapshot()['report']
    data['average_debt'] = round(data['total_debt']/data['customer_count'],2) if data['customer_count'] else 0
    if not download:
        return render_template('report.html', report=data)
    output = StringIO()
    writer = csv.writer(output)
    writer.writerow(['Report Title','Value'])
    for label, key in [('Total Customers','customer_count'),('Total Payments','total_payments'),('Total Debt','total_debt')]:
        writer.writerow([label,data[key]])
    return Response(output.getvalue(),mimetype='text/csv',headers={'Content-Disposition':'attachment;filename=crm_report.csv'})


def analysis():
    data = snapshot()
    daily = {row['date']:row['total_payment'] for row in data['analysis_daily']}
    today = date.today()
    return jsonify(payment_data=[dict(date=(today-timedelta(days=i)).isoformat(),
        total_payment=daily.get((today-timedelta(days=i)).isoformat(),0)) for i in range(29,-1,-1)],
        total_debt=data['report']['total_debt'],total_collected=data['report']['total_payments'],
        most_purchased_products=[dict(product=row['name'],count=row['count']) for row in data['report']['product_report']],
        most_occurring_locations=data['locations'])


def sales_page():
    from services.auth_store import find_user
    user = find_user(identity()['user_id'])
    today = date.today()
    return render_template('agent_sales_history.html',agent_name=user['name'],agent_branch=user.get('branch') or '',
        default_start=today.replace(day=1).isoformat(),default_end=today.isoformat())


def sales_data(agent_id=None):
    uid = identity()['user_id']
    if agent_id is not None and agent_id != uid:
        abort(403)
    from services.auth_store import find_user
    user = find_user(uid)
    selected = period()
    data = snapshot(selected['start'],selected['end'])
    methods = data['methods']
    cash = sum(row['amount'] for row in methods if row['method'].lower()=='cash')
    split = dict(cash=cash,others=data['total_sales']-cash)
    daily = data['daily']
    if agent_id is not None:
        return jsonify(ok=True,agent=dict(id=uid,name=user['name'],branch=user.get('branch') or '',phone=user.get('phone') or ''),
            range=selected,daily_breakdown=daily,customers_paid=data['customers'],
            customers_paid_total_count=data['customers_paid'],customers_paid_truncated=data['customers_paid']>len(data['customers']),
            top_customers=data['customers'][:5],payment_methods=methods,payment_methods_cash_vs_others=split)
    active = int(data['payments_count']>0)
    average = round(data['total_sales']/selected['days'],2)
    return jsonify(ok=True,range=selected,summary=dict(total_sales=data['total_sales'],
        total_payments_count=data['payments_count'],total_customers_paid=data['customers_paid'],total_active_agents=active,
        daily_average_sales=average,best_performing_agent=user['name'],best_performing_agent_sales=data['total_sales'],
        total_attendance=data['customers_paid'],total_work_days=data['work_days'],total_agents=1,inactive_agents=1-active),
        table=[dict(agent_id=uid,agent_name=user['name'],branch=user.get('branch') or '',total_sales=data['total_sales'],
                    payments_count=data['payments_count'],customers_paid=data['customers_paid'],work_days=data['work_days'],
                    avg_per_day=average,performance_pct=100 if active else 0)],
        charts=dict(daily_sales_trend=daily,sales_per_agent=[dict(agent_name=user['name'],sales=data['total_sales'])],
                    active_vs_inactive_agents=dict(active=active,inactive=1-active)),
        payment_methods=methods,payment_methods_cash_vs_others=split)


def commissions():
    data = snapshot()
    rows = data['commissions']
    for row in rows:
        row['timestamp'] = datetime.fromisoformat(row['created_at'].replace('Z','+00:00'))
    return render_template('account_balance.html',commissions=rows,total_commission=data['commission_total'])


def closed_cards():
    today = date.today()
    start = day(request.args.get('start'),today-timedelta(days=30))
    end = day(request.args.get('end'),today)
    if end < start:
        abort(400)
    data = snapshot(start.isoformat(),end.isoformat())
    rows = []
    for row in data['closed_cards']:
        rows.append({**row,'closed_at':datetime.fromisoformat(row['closed_at'].replace('Z','+00:00')),
            'kept_amount_num':row['kept_amount'],'forfeited_amount_num':row['forfeited_amount'],
            'payload':row['metadata'],'customer':dict(name=row['customer_name'],phone_number=row['phone_number'],branch=row['branch']),
            'selected_purchase':{'product':{'name':row['metadata'].get('selected_product_name','')}}})
    return render_template('agent_closed_cards.html',rows=rows,page=page_number(),
        total_pages=max(1,ceil(data['closure_counts']['total_closed']/25)),start=start.isoformat(),end=end.isoformat(),counts=data['closure_counts'])


def complaints():
    uid = identity()['user_id']
    bucket = request.args.get('bucket','open')
    status = request.args.get('status','').strip()
    term = request.args.get('q','').strip()[:200]
    data = store.rpc('agent_complaint_listing',dict(p_actor=uid,p_bucket=bucket,p_status=status,p_search=term,p_page=page_number()))
    items = [{**row,'ticket_no':row['ticket_number'],'date_reported':datetime.fromisoformat(row['created_at'].replace('Z','+00:00'))} for row in data['items']]
    return render_template('agent_complaint.html',items=items,stats=data['stats'],
        filters=dict(bucket=bucket,status=status,q=term),statuses=['Assigned','In Progress','Waiting for Customer','Resolved'],
        page=page_number(),total_pages=max(1,ceil(data['total']/200)))


def complaint_status(complaint_id):
    payload = request.get_json(silent=True) or request.form
    return jsonify(store.rpc('agent_complaint_status',dict(p_actor=identity()['user_id'],p_complaint=complaint_id,p_status=payload.get('status',''))))


def timeline():
    return jsonify(store.rpc('agent_customer_timeline',dict(p_actor=identity()['user_id'],
        p_customer=request.args.get('customer_id') or None,p_phone=request.args.get('phone') or None)))


def timeline_add():
    data=request.get_json(silent=True) or request.form.to_dict()
    uid=identity()['user_id']
    current=store.rpc('agent_customer_timeline',dict(p_actor=uid,p_customer=data.get('customer_id') or None,p_phone=data.get('phone') or None))
    key=request.headers.get('Idempotency-Key') or data.get('request_key')
    if not isinstance(key,str) or not 8<=len(key)<=200:abort(400,description='A request key is required.')
    return jsonify(store.rpc('agent_support_mutation',dict(p_actor=uid,p_operation='customer_activity',p_request_key=key,
        p_data=dict(customer_id=current['customer']['id'],title=data.get('title') or 'Manual activity',note=data.get('note',''),activity_type=data.get('activity_type') or 'manual'))))
