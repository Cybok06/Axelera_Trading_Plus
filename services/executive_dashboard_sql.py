"""Executive dashboard reads aggregated by PostgreSQL, never by document queries."""
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo


def today_accra():
    return datetime.now(ZoneInfo('Africa/Accra')).date()


def snapshot(range_key='today', today=None):
    from db import get_supabase_admin
    range_key = range_key if range_key in {'today', 'week', 'month'} else 'today'
    data = get_supabase_admin().rpc('executive_dashboard_snapshot', {
        'p_today': (today or today_accra()).isoformat(), 'p_range': range_key,
    }).execute().data
    if not isinstance(data, dict):
        raise RuntimeError('Supabase returned an invalid dashboard snapshot.')
    return data


def insights(data):
    kpis = dict(data['raw_kpis'])
    current, previous = kpis['sales_today'], kpis['sales_yesterday']
    change = round((current - previous) / previous * 100, 1) if previous else (100 if current else 0)
    kpis.update(
        sales_change_pct=change,
        sales_change_dir=('up' if change >= 0 else 'down') if current != previous else 'no_change',
        avg_payment_today=round(current / kpis['payments_count_today'], 2) if kpis['payments_count_today'] else 0,
        expense_vs_sales_pct_mtd=round(kpis['expenses_mtd'] / kpis['sales_mtd'] * 100, 1) if kpis['sales_mtd'] else 0,
    )
    charts = dict(data['charts'])
    categories = data['expense_week_categories']
    charts['expense_week_by_cat'] = {
        'labels': [item['category'] for item in categories],
        'values': [item['total'] for item in categories],
    }
    return dict(ok=True, kpis=kpis, leads=data['leads'], conversions=data['conversions'],
                conversion_ratio={key: round(data['conversions'][key] / value * 100, 1) if value else 0
                                  for key, value in data['leads'].items()},
                charts=charts, leaderboards=data['leaderboards'], expense_week_categories=categories)


def products(data, range_key):
    result = dict(data['products'])
    rows = result['top_products']
    result.update(ok=True, range=range_key, chart={
        'labels': [item['name'] for item in rows],
        'units': [item['units'] for item in rows],
        'revenue': [item['revenue'] for item in rows],
    })
    return result


def closed_cards(start=None, end=None, today=None):
    from db import get_supabase_admin
    today = today or today_accra()
    start = datetime.strptime(start, '%Y-%m-%d').date() if start else today - timedelta(days=30)
    end = datetime.strptime(end, '%Y-%m-%d').date() if end else today
    if end < start:
        raise ValueError('End date must be on or after start date.')
    return get_supabase_admin().rpc('executive_closed_cards_summary', {
        'p_today': today.isoformat(), 'p_start': start.isoformat(), 'p_end': end.isoformat(),
    }).execute().data
