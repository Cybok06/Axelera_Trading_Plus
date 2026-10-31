"""Agent completed cards, analytics and exports through ownership-scoped SQL."""
import csv
from datetime import date, datetime, timedelta
from io import StringIO
from math import ceil

from flask import abort, render_template, request, Response, stream_with_context

from services import agent_sql
from services.agent_reports_sql import identity, day, page_number


def filters():
    today=date.today()
    start=day(request.args.get('start'),today-timedelta(days=30))
    end=day(request.args.get('end'),today)
    if end<start or (end-start).days>3660:
        abort(400)
    status=request.args.get('delivery_status','').strip().lower()
    if status=='not_delivered':status='pending'
    if status not in {'','pending','packaging','delivering','delivered','cancelled','closed','unknown'}:
        abort(400)
    return dict(p_actor=identity()['user_id'],p_start=start.isoformat(),p_end=end.isoformat(),p_status=status)


def snapshot(params,page):
    result=agent_sql.rpc('agent_completed_cards',{**params,'p_page':page})
    for row in result['rows']:
        row['created_at']=datetime.fromisoformat(row['created_at'].replace('Z','+00:00'))
    return result


def page(analytics=False):
    params=filters();result=snapshot(params,page_number())
    from routes.completed_cards import _date_quick_ranges
    context=dict(rows=result['rows'],start=params['p_start'],end=params['p_end'],page=page_number(),
        total_pages=max(1,ceil(result['total']/30)),can_mark_delivered=True,managers=[],branches=[],agents=[],
        selected_manager='',selected_branch='',selected_agent='',selected_delivery_status=params['p_status'],quick_ranges=_date_quick_ranges())
    if analytics:
        totals=result['totals'];count=totals['total_completed']
        totals.update(delivered_pct=round(100*totals['delivered']/count,1) if count else 0,
            avg_value=round(totals['total_value']/count,2) if count else 0)
        context.update(totals=totals,delivery=result['delivery'],trend=result['trend'],top_branches=result['top_branches'],
            top_agents=result['top_agents'],top_products=result['top_products'],use_week=False)
    return render_template('completed_cards_analytics.html' if analytics else 'completed_cards.html',**context)


def export():
    params=filters()
    first=snapshot(params,1)
    def generate():
        buffer=StringIO();writer=csv.writer(buffer)
        writer.writerow(['Submitted','Customer','Phone','Product','Quantity','Paid','Total','Status'])
        yield buffer.getvalue();buffer.seek(0);buffer.truncate(0)
        for number in range(1,max(1,ceil(first['total']/30))+1):
            result=first if number==1 else snapshot(params,number)
            for row in result['rows']:
                # CSV exports can be opened in Excel; escape formula-like text.
                def safe(value):
                    return "'"+value if isinstance(value,str) and value.startswith(('=','+','-','@','\t','\r')) else value
                writer.writerow([row['created_at'].isoformat(),safe(row['customer_name']),safe(row['customer_phone']),
                    safe(row['product_name']),row['qty_resolved'],row['total_paid_selected_product'],row['product_total_resolved'],row['status_label']])
            yield buffer.getvalue();buffer.seek(0);buffer.truncate(0)
    return Response(stream_with_context(generate()),mimetype='text/csv',headers={'Content-Disposition':'attachment;filename=completed-cards.csv'})
