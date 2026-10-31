"""Flask contracts for native SQL workflows. RPCs are mocked, not document queries."""
from copy import deepcopy
from unittest.mock import MagicMock

import pytest
from flask_login import UserMixin


def workspace():
    return dict(customers=[dict(_id='customer',name='Customer One',phone_number='0200000000',
        date_registered='2026-10-29T10:00:00+00:00',location='Accra',occupation='Trader',comment='',
        image_url='',coordinates=None,status='active',lead_stage='customer',total_paid=50,
        last_payment_date='2026-10-29',today_paid=50,is_favorite=False)],
        purchases=[dict(_id='purchase',customer_id='customer',product_id='product',product_name='Chair',
            product_index=0,quantity=1,unit_price=100,total_price=100,amount_paid=50,
            purchase_type='Layaway',purchase_date='2026-10-29',end_date='2027-04-29',status='payment_ongoing')],
        payments=[dict(_id='payment',customer_id='customer',customer_name='Customer One',
            date='2026-10-29',created_at='2026-10-29T10:00:00Z',amount=50,payment_type='PRODUCT',
            method='Cash',product_index=0,product_name='Chair')],
        favorites=[],products=[dict(_id='product',name='Chair',category='Furniture',brand='',
            installment_price=100,cash_price=90,wholesale_price=80,image_url='',active=True)],
        packages=[],account_money_total=50,total_collected_today=50,total_customers=1,
        stats=dict(total_customers=1,active_count=1,not_active_count=0,favorites_count=0,
                   attends_today_count=1,total_collected_today=50))


@pytest.fixture
def native_app(monkeypatch):
    import app as application
    from services import auth_store,agent_sql,agent_auxiliary_sql
    from services import activity_audit
    user=dict(_id='agent',username='test_agent',name='Agent One',role='agent',auth_version='0',
              status='Active',manager_id='manager',branch='Accra',settings={})
    class LoginUser(UserMixin):
        id='agent'; role='agent'; username='test_agent'; name='Agent One'
        auth_version='0';login_blocked=False
    monkeypatch.setattr(application,'get_user_by_id',lambda uid: LoginUser())
    monkeypatch.setattr(auth_store,'find_user',lambda uid:dict(user))
    monkeypatch.setattr(auth_store,'linked_profiles',lambda doc:[dict(user)])
    result=workspace()
    monkeypatch.setattr(agent_sql,'workspace',lambda *a,**kw:deepcopy(result))
    def read_rpc(name, params):
        if name=='agent_customer_financials':
            return dict(susu_total=0,susu_withdrawn=0,penalties=[],has_penalties=False)
        if name=='agent_target_progress':
            return []
        if name=='agent_payment_listing':
            return dict(total_customers=1,groups=[dict(customer_id='customer',customer_name='Customer One',
                total_amount=50,payment_count=1,amounts=[50],receipt_records=deepcopy(result['payments']))])
        if name=='product_card_workspace':
            return dict(cards=[],balances=[],people=[],events=[],product_options=[])
        if name=='activation_workspace':
            return dict(activations=[],people=[],counts=[],customers=[],leaders=[],locations=[])
        if name=='undelivered_workspace':
            return dict(rows=[],total=0,branches=[],counts=dict(pending_total=0,due_soon=0,overdue=0))
        if name=='staff_loan_workspace':
            return dict(loans=[],employees=[],summary=dict(principal=0,paid=0,remaining=0,overdue=0,next_due=None))
        if name=='agent_completed_cards':
            return dict(rows=[],total=0,totals=dict(total_completed=0,total_qty=0,total_paid=0,total_value=0,
                delivered=0,total_profit=None,profit_available=False),delivery={},trend=[],top_branches=[],top_agents=[],top_products=[])
        raise AssertionError('Unexpected or unmocked SQL RPC: '+name)
    monkeypatch.setattr(agent_sql,'rpc',read_rpc)
    summary=dict(range_total=50,range_count=1,today_total=50,today_count=1,
                 pending_tasks=0,complaints_count=0,deliveries_count=0,commission_total=0)
    monkeypatch.setattr(agent_auxiliary_sql,'summary',lambda *a,**kw:dict(summary))
    monkeypatch.setattr(activity_audit,'log_activity',lambda **kw:None)
    from services import sql_receipts
    monkeypatch.setattr(sql_receipts,'enabled',lambda uid:False)
    monkeypatch.setattr(sql_receipts,'tracking',lambda rows:rows)
    monkeypatch.setattr(sql_receipts,'saved_receipt',lambda payment_id:{'document_id':payment_id})
    client=application.app.test_client()
    with client.session_transaction() as state:
        state.update(user_id='agent',agent_id='agent',role='agent',auth_version='0',_user_id='agent:0',_fresh=True)
    return application.app,client


@pytest.mark.parametrize('path',[
    '/dashboard/agent','/customer/register','/view/customers','/view/customers/ajax',
    '/view/customer/customer','/view/customer/customer/tab/payments',
    '/view/customer/customer/tab/products','/view/customer/customer/tab/susu',
    '/view/customer/customer/report.pdf','/payment/add_payment','/payment/all_payments',
    '/payment/payment/product_paid?customer_id=customer&product_index=0',
    '/sell/','/product/products','/sales-close/',
])
def test_native_agent_pages_render_without_document_calls(native_app,path):
    _,client=native_app
    response=client.get(path)
    assert response.status_code==200,(path,response.get_data(as_text=True)[:300])


def test_payment_route_requires_idempotency_and_uses_server_identity(native_app,monkeypatch):
    _,client=native_app
    from services import agent_sql
    rpc=MagicMock(return_value=dict(ok=True,customer_id='customer',payment_id='payment'))
    monkeypatch.setattr(agent_sql,'rpc',rpc)
    data=dict(customer_id='customer',product_id='0',amount='50',method='Cash')
    assert client.post('/payment/add_payment',data=data).status_code==400
    response=client.post('/payment/add_payment',data=data,headers={'Idempotency-Key':'request-test-123'})
    assert response.status_code==200
    assert rpc.call_args.args[1]['p_actor']=='agent'
    assert rpc.call_args.args[1]['p_data']['amount']=='50.00'
    assert response.json['receipt']['document_id']=='payment'


@pytest.mark.parametrize('amount',['NaN','Infinity','-1','0','1.005','not a number'])
def test_invalid_money_never_reaches_sql(native_app,monkeypatch,amount):
    _,client=native_app
    from services import agent_sql
    rpc=MagicMock();monkeypatch.setattr(agent_sql,'rpc',rpc)
    assert client.post('/payment/add_payment',data={'amount':amount},headers={'Idempotency-Key':'request-test-123'}).status_code==400
    rpc.assert_not_called()


def test_cross_site_cash_write_is_rejected(native_app):
    _,client=native_app
    response=client.post('/payment/add_payment',data={},headers={'Origin':'https://untrusted.example'})
    assert response.status_code==403


def test_sql_converted_route_files_have_no_document_driver():
    from pathlib import Path
    import ast
    for name in ['customer.py','view.py','payment.py','product.py','sell.py',
                 'dashboard_agent.py','sales_close_agent.py','agent_account.py','agent_profile.py',
                 'analysis.py','report.py','agent_tasks.py','todo.py','login_logs.py',
                 'routes/agent_sidebar.py','routes/agent_complaints.py','routes/agent_closed_cards.py',
                 'routes/agent_sales_history.py','routes/agent_payroll.py']:
        source=Path(name).read_text(encoding='utf-8')
        tree=ast.parse(source)
        assert not any(isinstance(n,ast.ImportFrom) and n.module and n.module.startswith(('pymongo','bson')) for n in ast.walk(tree)),name
        assert not any(isinstance(n,ast.Call) and isinstance(n.func,ast.Attribute) and n.func.attr in {'find','find_one','insert_one','aggregate','update_one'} for n in ast.walk(tree)),name


@pytest.fixture
def report_app(native_app,monkeypatch):
    from services import agent_reports_sql
    report=dict(customer_count=500,new_customers_count=30,total_payments=4500,
        payments_this_month=1200,product_report=[dict(name='Chair',count=12)],
        total_sales=5000,total_debt=5000,active_count=450,inactive_count=50,today_sales=100,today_payments=50)
    snapshot=dict(report=report,total_sales=1200,payments_count=400,customers_paid=350,
        work_days=20,daily=[dict(date='2026-10-30',sales=1200,payments_count=400,customers_paid=350)],
        methods=[dict(method='Cash',amount=900,count=300),dict(method='MoMo',amount=300,count=100)],
        customers=[dict(customer_id='customer',name='Customer One',phone='0200000000',total_sales=50,payments_count=1,methods=['Cash'])],
        locations=[dict(location='Accra',count=500)],analysis_daily=[],commissions=[],commission_total=250,
        closed_cards=[],closure_counts=dict(total_closed=0,closed_today=0,closed_week=0,closed_month=0))
    monkeypatch.setattr(agent_reports_sql,'snapshot',lambda *a,**kw:deepcopy(snapshot))
    return native_app


@pytest.mark.parametrize('path',[
    '/analysis/','/analysis/report_data','/report/reports','/report/download_report',
    '/agent/account_balance','/agent/closed-cards','/agent/sales-history/',
    '/agent/sales-history/data','/agent/sales-history/agent/agent/details','/agent/payroll',
])
def test_remaining_agent_reports_render(report_app,path):
    _,client=report_app
    response=client.get(path)
    assert response.status_code==200,(path,response.get_data(as_text=True)[:500])


def test_sales_totals_are_not_recomputed_from_truncated_customer_rows(report_app):
    _,client=report_app
    data=client.get('/agent/sales-history/data').json
    assert data['summary']['total_sales']==1200
    assert data['summary']['total_customers_paid']==350
    assert data['payment_methods_cash_vs_others']==dict(cash=900,others=300)
    detail=client.get('/agent/sales-history/agent/agent/details').json
    assert detail['customers_paid_total_count']==350
    assert detail['customers_paid_truncated'] is True


def test_agent_cannot_read_other_agent_sales(report_app):
    _,client=report_app
    assert client.get('/agent/sales-history/agent/another-agent/details').status_code==403


def test_report_rpc_uses_authenticated_agent_and_validates_range(native_app,monkeypatch):
    from services import agent_reports_sql,agent_sql
    app,client=native_app
    rpc=MagicMock(return_value={})
    monkeypatch.setattr(agent_sql,'rpc',rpc)
    with app.test_request_context('/agent/sales-history/data?agent_id=another-agent'):
        monkeypatch.setattr(agent_reports_sql,'identity',lambda:dict(user_id='agent',role='agent'))
        agent_reports_sql.snapshot('2026-10-01','2026-10-30')
    assert rpc.call_args.args[1]['p_actor']=='agent'
    assert client.get('/agent/sales-history/data?range=custom&start=2026-10-30&end=2026-10-01').status_code==400


def test_agent_complaint_updates_use_current_identity(native_app,monkeypatch):
    from services import agent_sql
    _,client=native_app
    rpc=MagicMock(return_value=dict(ok=True,status='Resolved'))
    monkeypatch.setattr(agent_sql,'rpc',rpc)
    response=client.post('/agent/complaints/ticket/status',json=dict(status='Resolved',agent_id='another-agent'))
    assert response.status_code==200
    assert rpc.call_args.args==('agent_complaint_status',dict(p_actor='agent',p_complaint='ticket',p_status='Resolved'))


def test_agent_mutation_origin_checks_cover_shared_features(native_app):
    _,client=native_app
    for path in ['/agent/complaints/ticket/status','/todo','/attendance/api/action','/activities/api/add']:
        assert client.post(path,json={},headers={'Origin':'https://untrusted.example'}).status_code==403


@pytest.mark.parametrize('path',[
    '/agent/sales-history/data','/report/download_report','/agent/account_balance','/agent/payroll/months'
])
def test_agent_only_routes_reject_manager_before_sql(native_app,monkeypatch,path):
    import login
    from services import agent_sql
    _,client=native_app
    monkeypatch.setattr(login,'get_current_identity',lambda:dict(is_authenticated=True,role='manager',user_id='manager'))
    rpc=MagicMock()
    monkeypatch.setattr(agent_sql,'rpc',rpc)
    assert client.get(path).status_code==403
    rpc.assert_not_called()


@pytest.mark.parametrize('path',[
    '/agent/payroll/months','/agent/payroll/history','/agent/payroll/month/2026-10'
])
def test_payroll_reads_require_ownership_and_approval(native_app,monkeypatch,path):
    from services import agent_payroll_sql
    _,client=native_app
    query=MagicMock()
    for method in ('select','eq','in_','order','range','limit'):
        getattr(query,method).return_value=query
    query.execute.return_value.data=[]
    source=MagicMock(return_value=query)
    monkeypatch.setattr(agent_payroll_sql,'table',source)
    response=client.get(path)
    assert response.status_code==200
    source.assert_called_once_with('employee_payroll_entries')
    assert (('employee_id','agent'),{}) in [(call.args,call.kwargs) for call in query.eq.call_args_list]
    query.in_.assert_called_once_with('status',['Approved','Paid'])


def test_complaint_search_passes_bound_text_to_scoped_rpc(native_app,monkeypatch):
    from services import agent_sql
    _,client=native_app
    rpc=MagicMock(return_value=dict(items=[],stats=dict(open=0,resolved=0,total=0),total=0))
    monkeypatch.setattr(agent_sql,'rpc',rpc)
    response=client.get('/agent/complaints/',query_string=dict(q='name%,status.eq.Resolved',agent_id='other'))
    assert response.status_code==200
    assert rpc.call_args.args[0]=='agent_complaint_listing'
    assert rpc.call_args.args[1]['p_actor']=='agent'
    assert rpc.call_args.args[1]['p_search']=='name%,status.eq.Resolved'


@pytest.fixture
def personal_app(native_app,monkeypatch):
    from services import agent_personal_sql
    query=MagicMock()
    for method in ('select','eq','gte','lte','order','limit','range'):
        getattr(query,method).return_value=query
    query.execute.return_value.data=[]
    monkeypatch.setattr(agent_personal_sql,'table',lambda name:query)
    return native_app


@pytest.mark.parametrize('path',[
    '/attendance','/log-time','/attendance/api/today','/attendance/api/history',
    '/attendance/api/summary','/attendance/api/settings','/activities','/activities/api/list'
])
def test_agent_attendance_and_activity_reads_use_sql(personal_app,path):
    _,client=personal_app
    response=client.get(path)
    assert response.status_code==200,(path,response.get_data(as_text=True)[:400])


def test_attendance_requires_request_key_and_uses_authenticated_actor(native_app,monkeypatch):
    from services import agent_sql
    _,client=native_app
    rpc=MagicMock(return_value=dict(ok=True,attendance={}))
    monkeypatch.setattr(agent_sql,'rpc',rpc)
    assert client.post('/attendance/api/action',json={'action':'report_to_work'}).status_code==400
    rpc.assert_not_called()
    response=client.post('/attendance/api/action',json={'action':'report_to_work','user_id':'other'},headers={'Idempotency-Key':'attendance-test'})
    assert response.status_code==200
    assert rpc.call_args.args[0]=='agent_personal_mutation'
    assert rpc.call_args.args[1]['p_actor']=='agent'
    assert rpc.call_args.args[1]['p_data']['location']['captured_at'] is None


def test_invalid_activity_and_location_never_reach_sql(native_app,monkeypatch):
    from services import agent_sql
    _,client=native_app
    rpc=MagicMock()
    monkeypatch.setattr(agent_sql,'rpc',rpc)
    assert client.post('/attendance/api/action',json=dict(action='report_to_work',location_status='granted',location=dict(latitude=91,longitude=0,accuracy=1))).status_code==400
    assert client.post('/activities/api/add',json=dict(title='',activity_date='2026-10-30')).status_code==400
    rpc.assert_not_called()


def test_leave_cannot_change_employee_or_approve_itself(native_app,monkeypatch):
    from datetime import date
    from services import agent_sql
    _,client=native_app
    rpc=MagicMock(return_value=dict(ok=True,status='Pending',leave_id='leave'))
    monkeypatch.setattr(agent_sql,'rpc',rpc)
    data=dict(employee_id='other',start_date=date.today().isoformat(),days='1',leave_type='Annual',reason='Personal',status='Approved')
    assert client.post('/attendance/api/leave',json=data).status_code==403
    data['employee_id']='agent'
    response=client.post('/attendance/api/leave',json=data,headers={'Idempotency-Key':'leave-test-key'})
    assert response.status_code==200
    assert response.json['status']=='Pending'
    assert 'status' not in rpc.call_args.args[1]['p_data']


@pytest.mark.parametrize('path',[
    '/completed-cards','/completed-cards/analytics','/completed-cards/export.csv',
    '/completed-cards/options/branches','/completed-cards/options/agents',
    '/cards/agent/my','/agent/cards-tracker','/agent/cards-tracker/data',
    '/agent/product-cards','/api/product-cards/agent/overview'
])
def test_agent_card_pages_and_exports_use_sql(native_app,path):
    _,client=native_app
    response=client.get(path)
    assert response.status_code==200,(path,response.get_data(as_text=True)[:400])


def test_card_consume_does_not_accept_another_actor(native_app,monkeypatch):
    from services import agent_sql
    _,client=native_app
    rpc=MagicMock(return_value=dict(ok=True))
    monkeypatch.setattr(agent_sql,'rpc',rpc)
    response=client.post('/agent/cards-tracker/consume',json=dict(product_id='product',qty_used=1,agent_id='other'),headers={'Idempotency-Key':'consume-test-key'})
    assert response.status_code==200
    assert rpc.call_args.args[1]['p_actor']=='agent'
    assert rpc.call_args.args[1]['p_data']['qty']==1


def test_completed_delivery_uses_photo_and_sql_confirmation(native_app,monkeypatch):
    from services import agent_sql,sql_images
    _,client=native_app
    monkeypatch.setattr(sql_images,'upload',lambda file:dict(image_url='https://example.com/evidence.png'))
    rpc=MagicMock(return_value=dict(ok=True))
    monkeypatch.setattr(agent_sql,'rpc',rpc)
    response=client.post('/completed-cards/customer/0/mark-delivered',data={})
    assert response.status_code==200
    assert rpc.call_args.args==('agent_confirm_delivery',dict(p_actor='agent',p_customer='customer',p_index=0,p_evidence='https://example.com/evidence.png'))


@pytest.mark.parametrize('path',[
    '/undelivered_items','/undelivered-products','/undelivered_items/data','/undelivered_items/count_due',
    '/staff-loans','/api/staff-loans/mine','/agent/activations','/api/activations','/api/activations/alerts'
])
def test_agent_missing_products_loans_and_activation_shells(native_app,path):
    _,client=native_app
    response=client.get(path)
    assert response.status_code==200,(path,response.get_data(as_text=True)[:400])


def test_activation_request_uses_current_actor(native_app,monkeypatch):
    from services import agent_sql
    _,client=native_app
    calls=[]
    def rpc(name,params):
        calls.append((name,params))
        if name=='activation_mutation':return dict(ok=True)
        if name=='activation_workspace':return dict(activations=[dict(my_status='pending')])
        raise AssertionError(name)
    monkeypatch.setattr(agent_sql,'rpc',rpc)
    response=client.post('/api/activations/00000000-0000-0000-0000-000000000001/request-going',json=dict(user_id='other'),headers={'Idempotency-Key':'activation-request-test'})
    assert response.status_code==200
    assert calls[0][1]['p_actor']=='agent'
    assert 'user_id' not in calls[0][1]['p_data']
