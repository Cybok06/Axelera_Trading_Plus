"""Receipt integration tests run exclusively against an isolated in-memory database."""
import importlib.util
from datetime import datetime, timedelta
from functools import wraps
from pathlib import Path
import sys
import types
from unittest.mock import patch

import mongomock
import pytest
from bson import ObjectId
from flask import Flask, abort, session, render_template
from flask_login import LoginManager, UserMixin, current_user
from jinja2 import ChoiceLoader, DictLoader


@pytest.fixture
def printer_app():
    database = mongomock.MongoClient().db
    fake_db = types.ModuleType('db'); fake_db.db = database
    login = types.ModuleType('login')
    login.get_current_identity = lambda: {'user_id': current_user.id, 'role': current_user.role}
    def role_required(role):
        def decorate(fn):
            @wraps(fn)
            def guarded(*args, **kwargs):
                if not current_user.is_authenticated or current_user.role != role:
                    abort(403)
                return fn(*args, **kwargs)
            return guarded
        return decorate
    login.role_required = role_required
    def load(name, filename):
        spec = importlib.util.spec_from_file_location(name, filename)
        module = importlib.util.module_from_spec(spec)
        sys.modules[name] = module
        spec.loader.exec_module(module)
        return module
    with patch.dict(sys.modules, {'db': fake_db, 'login': login}):
        access = load('services.printer_access', 'services/printer_access.py')
        printing = load('services.payment_printing', 'services/payment_printing.py')
        payments = load('_printer_payment_test', 'payment.py')
        access_routes = load('_printer_access_test', 'routes/printer_access.py')
        ids = {key: ObjectId() for key in ['agent', 'other', 'executive', 'manager']}
        for key, oid in ids.items():
            database.users.insert_one({'_id': oid, 'name': key.title(),
                'role': 'agent' if key == 'other' else key,
                'branch': 'Accra', 'manager_id': ids['manager']})
        customer = ObjectId()
        database.customers.insert_one({'_id': customer, 'name': 'Ama <unsafe>',
            'agent_id': str(ids['agent']), 'phone_number': '0240000000'})
        payments.get_accessible_agent_ids = lambda uid: [str(uid)]
        root = Path(__file__).resolve().parents[1]
        app = Flask(__name__, template_folder=str(root/'templates'), static_folder=str(root/'static'))
        app.secret_key = 'isolated-printer-test'; app.testing = True
        manager = LoginManager(app)
        class User(UserMixin):
            def __init__(self, doc): self.id = str(doc['_id']); self.role = doc['role']
        @manager.user_loader
        def user_loader(uid):
            doc = database.users.find_one({'_id': ObjectId(uid)})
            return User(doc) if doc else None
        app.jinja_loader = ChoiceLoader([DictLoader({'side_bar.html': '', 'executive_sidebar.html': ''}), app.jinja_loader])
        app.url_build_error_handlers.append(lambda error, endpoint, values: '/_unused/' + endpoint)
        app.register_blueprint(payments.payment_bp, url_prefix="/payment")
        app.register_blueprint(access_routes.printer_access_bp)
        @app.get('/_signin/<key>')
        def signin(key):
            session.clear(); session['_user_id'] = str(ids[key]); session['_fresh'] = True
            session['payment_print_csrf'] = 'csrf'
            return 'ok'
        @app.get('/_printer')
        def printer_page():
            return ('<link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/bootstrap@5.3.3/dist/css/bootstrap.min.css">'
                    '<script src="https://cdn.jsdelivr.net/npm/bootstrap@5.3.3/dist/js/bootstrap.bundle.min.js"></script>'
                    + render_template('partials/payment_printer.html', printer_enabled=True, printer_csrf='csrf'))
        client = app.test_client(); client.get('/_signin/agent')
        yield app, client, database, ids, customer, access, printing


def save_payment(env):
    app, client, db, ids, customer, access, _ = env
    access.set_access('branch', 'Accra', True, str(ids['executive']))
    result = client.post('/payment/add_payment', data={'customer_id': str(customer), 'amount': '25.50', 'is_susu': 'yes'},
                         headers={'X-Requested-With': 'XMLHttpRequest'})
    assert result.status_code == 200, result.data
    assert result.json['ok']
    return result.json['receipt']


def action(client, receipt, kind, **data):
    return client.post('/payment/payment-receipts/' + receipt['document_id'] + '/' + kind,
                       json=data, headers={'X-Printer-CSRF': 'csrf'})


def test_access_inheritance_overrides_and_revocation(printer_app):
    _, _, db, ids, _, access, _ = printer_app
    assert not access.has_printer_access(ids['agent'])
    access.set_access('branch', 'Accra', True, 'executive')
    assert access.has_printer_access(ids['agent']) and access.has_printer_access(ids['other'])
    access.set_access('agent', str(ids['agent']), False, 'executive')
    assert not access.has_printer_access(ids['agent'])
    access.set_access('agent', str(ids['agent']), None, 'executive')
    assert access.has_printer_access(ids['agent'])
    access.set_access('branch', 'Accra', False, 'executive')
    access.set_access('agent', str(ids['agent']), True, 'executive')
    assert access.has_printer_access(ids['agent']) and not access.has_printer_access(ids['other'])
    db.users.update_one({'_id': ids['other']}, {'$unset': {'branch': ''}})
    assert access.agent_branch(db.users.find_one({'_id': ids['other']})) == 'Accra'
    assert not access.has_printer_access(ids['executive'])


def test_payment_claim_complete_once_and_server_timing(printer_app):
    _, client, db, ids, _, _, _ = printer_app
    receipt = save_payment(printer_app)
    assert receipt['printer_enabled'] is True
    payment = db.payments.find_one({})
    assert payment['printed'] is False and payment['printed_at'] is None
    assert payment['payment_recorded_at'] == payment['created_at']
    assert action(client, receipt, 'skip').status_code == 400
    assert db.payments.find_one({})['print_status'] == 'pending'
    claim = action(client, receipt, 'claim')
    assert claim.status_code == 200
    assert action(client, receipt, 'claim').status_code == 409
    assert action(client, receipt, 'skip').status_code == 400
    token = claim.json['token']
    assert action(client, receipt, 'finish', token='wrong', outcome='printed').status_code == 409
    db.payments.update_one({}, {'$set': {'payment_recorded_at': datetime.utcnow() - timedelta(seconds=10)}})
    done = action(client, receipt, 'finish', token=token, outcome='printed')
    assert done.json['receipt']['printed'] is True
    assert done.json['receipt']['print_delay_seconds'] >= 10
    assert action(client, receipt, 'claim').status_code == 409
    assert action(client, receipt, 'finish', token=token, outcome='printed').json['receipt']['printed_at'] == done.json['receipt']['printed_at']
    assert db.payments.count_documents({}) == 1


def test_unauthorized_csrf_cross_agent_and_uncertain_lock(printer_app):
    _, client, db, ids, _, access, _ = printer_app
    receipt = save_payment(printer_app)
    assert client.post('/payment/payment-receipts/'+receipt['document_id']+'/claim', json={}).status_code == 403
    client.get('/_signin/other')
    assert action(client, receipt, 'claim').status_code == 409
    client.get('/_signin/agent')
    access.set_access('agent', str(ids['agent']), False, 'executive')
    assert action(client, receipt, 'claim').status_code == 403
    access.set_access('agent', str(ids['agent']), True, 'executive')
    claim = action(client, receipt, 'claim').json
    access.set_access('agent', str(ids['agent']), False, 'executive')
    assert action(client, receipt, 'finish', token=claim['token'], outcome='uncertain').status_code == 200
    assert db.payments.find_one({})['printed'] is False
    access.set_access('agent', str(ids['agent']), True, 'executive')
    assert action(client, receipt, 'claim').status_code == 409


def test_executive_page_and_default_legacy_flow(printer_app):
    _, client, db, ids, _, access, _ = printer_app
    assert client.get('/executive/printer-access').status_code == 403
    assert b'paymentPrinterPanel' not in client.get('/payment/add_payment').data
    client.get('/_signin/executive')
    assert client.get('/executive/printer-access').status_code == 200
    with client.session_transaction() as state: csrf = state['printer_access_csrf']
    assert client.post('/executive/printer-access', data={'scope':'branch','target':'Accra','action':'grant','csrf':csrf}).status_code == 302
    client.get('/_signin/agent')
    assert b'paymentPrinterPanel' in client.get('/payment/add_payment').data
    assert access.has_printer_access(ids['agent'])


def test_atomic_concurrent_claims(printer_app):
    from concurrent.futures import ThreadPoolExecutor
    _, _, _, ids, _, _, printing = printer_app
    receipt = save_payment(printer_app)
    with ThreadPoolExecutor(max_workers=8) as pool:
        results = list(pool.map(lambda _: printing.claim_print(ObjectId(receipt['document_id']), ids['agent']), range(12)))
    assert sum(result is not None for result in results) == 1


def test_verified_momo_receipt_defaults_and_idempotence(printer_app):
    _, _, db, ids, customer, access, _ = printer_app
    module = sys.modules['_printer_payment_test']
    access.set_access('agent', str(ids['agent']), True, 'executive')
    attempt = {'reference': 'TEST-MOMO', 'customer_id': customer,
               'agent_id': str(ids['agent']), 'recorded_by_agent_id': str(ids['agent']),
               'manager_id': ids['manager'], 'amount': 15, 'amount_pesewas': 1500,
               'date': '2026-10-28', 'payment_type': 'SUSU', 'status': 'pending'}
    db.paystack_payment_attempts.insert_one(attempt)
    verified = {'status': 'success', 'reference': 'TEST-MOMO', 'amount': 1500,
                'currency': 'GHS', 'channel': 'mobile_money', 'id': 123}
    payment, created = module._finalize_momo_attempt('TEST-MOMO', verified)
    assert created and payment['printed'] is False
    assert payment['print_status'] == 'pending' and payment['payment_recorded_at']
    again, created = module._finalize_momo_attempt('TEST-MOMO', verified)
    assert not created and again['_id'] == payment['_id']
    assert db.payments.count_documents({}) == 1


def test_receipt_design_and_encoder_are_copied_from_prototype():
    root = Path(__file__).resolve().parents[1]
    prototype = (root/'printer_test-main/index.html').read_text(encoding='utf-8')
    javascript = (root/'static/js/payment_printer.js').read_text(encoding='utf-8')
    template = (root/'templates/partials/payment_printer.html').read_text(encoding='utf-8')
    css = (root/'static/payment_printer.css').read_text(encoding='utf-8')
    article = prototype[prototype.index('<article id="thermalReceipt"'):prototype.index('</article>')+len('</article>')]
    assert article in template
    styles = prototype[prototype.index('    .receipt-stage {'):prototype.index('    .print-anim-panel {')]
    assert styles in css
    encoder = prototype[prototype.index('      function sanitizePrinterText('):prototype.index('      async function writePrinterBytes(')]
    start = encoder.index('      function renderPaymentProgress(')
    end = encoder.index('      function createProgressCanvas(', start)
    encoder = encoder[:start] + encoder[end:]
    assert encoder in javascript
    assert 'receiptFormat:"short"' in javascript
    assert 'receiptPrintSkip' not in template + javascript


def test_receipt_urls_follow_deployment_mount(printer_app):
    import json
    import re
    _, client, _, ids, _, access, _ = printer_app
    access.set_access('agent', str(ids['agent']), True, 'executive')
    response = client.get('/payment/add_payment', environ_overrides={'SCRIPT_NAME': '/crm'})
    config = json.loads(re.search(r'<script id="paymentPrinterConfig"[^>]*>(.*?)</script>', response.text).group(1))
    assert config['pendingUrl'] == '/crm/payment/payment-receipts/pending'
    assert config['actionUrl'] == '/crm/payment/payment-receipts/__PAYMENT_ID__/__ACTION__'
