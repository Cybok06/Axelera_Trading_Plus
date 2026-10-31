"""Dashboard regression tests use SQL aggregate contracts, with no live writes."""
from copy import deepcopy
from datetime import date

import pytest

from services.executive_dashboard_sql import insights, products, closed_cards


def example_snapshot():
    return {
        'summary': {'total_customers': 2, 'total_products_sold': 3, 'business_records': 5},
        'raw_kpis': {'sales_today': 120, 'sales_yesterday': 100, 'payments_count_today': 2,
                     'customers_paid_today': 1, 'expense_today_approved': 10,
                     'expense_week_approved_total': 20, 'sales_mtd': 200, 'expenses_mtd': 30},
        'leads': {'today': 2, 'week': 4, 'month': 10},
        'conversions': {'today': 1, 'week': 2, 'month': 3},
        'charts': {'hourly': {'labels': [], 'today': [], 'yesterday': []},
                   'sales_month': {'labels': [], 'values': []},
                   'expense_month': {'labels': [], 'values': []}},
        'leaderboards': {'managers': [], 'agents': []},
        'expense_week_categories': [{'category': 'Transport', 'total': 20}],
        'products': {'summary': {'new_products_sold_count': 3, 'purchases_count': 2,
                                  'unique_customers': 1, 'revenue_total': 90},
                     'top_products': [{'name': 'Chair', 'units': 3, 'revenue': 90}],
                     'recent_products': []},
    }


def test_dashboard_preserves_financial_and_chart_contracts():
    data = example_snapshot()
    result = insights(data)
    assert result['kpis']['sales_change_pct'] == 20
    assert result['kpis']['avg_payment_today'] == 60
    assert result['kpis']['expense_vs_sales_pct_mtd'] == 15
    assert result['conversion_ratio'] == {'today': 50, 'week': 50, 'month': 30}
    assert result['charts']['expense_week_by_cat']['values'] == [20]
    assert products(data, 'week')['chart']['units'] == [3]
    assert 'sales_change_pct' not in data['raw_kpis']


def test_empty_dashboard_has_defined_ratios():
    data = example_snapshot()
    data['raw_kpis'] = {key: 0 for key in data['raw_kpis']}
    data['leads'] = dict.fromkeys(data['leads'], 0)
    data['conversions'] = dict.fromkeys(data['conversions'], 0)
    result = insights(data)
    assert result['kpis']['sales_change_pct'] == result['kpis']['avg_payment_today'] == 0
    assert result['kpis']['sales_change_dir'] == 'no_change'


@pytest.mark.parametrize('start,end', [('bad-date', None), ('2026-10-29', '2026-10-01')])
def test_closed_cards_rejects_invalid_dates_before_query(start, end):
    with pytest.raises(ValueError):
        closed_cards(start, end, today=date(2026, 10, 29))


@pytest.fixture
def dashboard_app(monkeypatch):
    monkeypatch.setenv('SUPABASE_URL', 'https://test.supabase.co')
    monkeypatch.setenv('SUPABASE_SECRET_KEY', 'sb_secret_fixture')
    import app as application
    from services import auth_store, executive_dashboard_sql, activity_audit
    doc = {'_id': '687b9959802464f783c5d4b6', 'username': 'cybok', 'name': 'CYBOK',
           'role': 'executive', 'auth_version': '0'}
    monkeypatch.setattr(auth_store, 'find_user', lambda uid: doc if uid == doc['_id'] else None)
    monkeypatch.setattr(auth_store, 'linked_profiles', lambda user: [doc])
    monkeypatch.setattr(executive_dashboard_sql, 'snapshot', lambda *a, **kw: deepcopy(example_snapshot()))
    monkeypatch.setattr(executive_dashboard_sql, 'closed_cards', lambda *a: {'ok': True, 'counts': {}, 'totals': {}, 'top_agents': []})
    monkeypatch.setattr(activity_audit, 'log_activity', lambda **kw: None)
    return application.app, doc


@pytest.mark.parametrize('path', ['/executive/dashboard', '/executive/dashboard/insights',
                                  '/executive/dashboard/products-insights', '/executive/dashboard/kpis-today',
                                  '/executive/dashboard/week-expenses-by-category', '/api/closed-cards/summary'])
def test_authenticated_dashboard_and_initial_data_requests(dashboard_app, path):
    app, doc = dashboard_app
    client = app.test_client()
    with client.session_transaction() as state:
        state.update(user_id=doc['_id'], executive_id=doc['_id'], role='executive', auth_version='0')
    response = client.get(path)
    assert response.status_code == 200
    if path != '/executive/dashboard':
        assert response.json['ok'] is True


def test_dashboard_requires_authorized_role(dashboard_app):
    app, _ = dashboard_app
    response = app.test_client().get('/executive/dashboard')
    assert response.status_code == 302 and '/login' in response.location


def test_other_unconverted_features_report_unavailable(dashboard_app, monkeypatch):
    app, doc = dashboard_app
    from services import executive_dashboard_sql
    from services.sql_database import UnmigratedDatabaseOperation
    def unmigrated(*args):
        raise UnmigratedDatabaseOperation('another_feature.find needs migration')
    monkeypatch.setattr(executive_dashboard_sql, 'snapshot', unmigrated)
    client = app.test_client()
    with client.session_transaction() as state:
        state.update(user_id=doc['_id'], executive_id=doc['_id'], role='executive', auth_version='0')
    response = client.get('/executive/dashboard/insights')
    assert response.status_code == 503
    assert response.json == {'ok': False, 'message': 'This feature is temporarily unavailable.'}
