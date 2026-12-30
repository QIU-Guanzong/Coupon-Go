"""Functional isolated-trial acceptance. Run this file in its own process."""
import os
from pathlib import Path
import secrets
import subprocess
import sys
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]


@pytest.fixture(scope='module')
def gateway(tmp_path_factory):
    # The public gateway can be collected in the same pytest process. Its
    # app modules captured a read-only database and production config.
    with pytest.MonkeyPatch.context() as patch:
        for name in list(sys.modules):
            if name == "app" or name.startswith("app.") or name == "trial_api":
                patch.delitem(sys.modules, name)
        yield _load_gateway(tmp_path_factory, patch)
        for name in list(sys.modules):
            if name == "app" or name.startswith("app.") or name == "trial_api":
                sys.modules.pop(name)


def _load_gateway(tmp_path_factory, patch):
    root = tmp_path_factory.mktemp('coupon-interactive-trial')
    (root / 'uploads').mkdir()
    (root / 'merchant-files').mkdir()
    settings = {
        'TRIAL_STATE_DIR': str(root), 'DATABASE_URL': f'sqlite:///{root}/template.db',
        'APP_ENV': 'dev', 'SCHEDULER_ENABLED': '0', 'SEED_ON_STARTUP': '0',
        'STRIPE_CONNECT_ENABLED': '1', 'UPLOAD_DIR': str(root / 'uploads'),
        'MERCHANT_FILE_DIR': str(root / 'merchant-files'),
        'TRIAL_PUBLIC_ORIGIN': 'http://testserver', 'CORS_ORIGINS': 'http://testserver',
        'TRIAL_COOKIE_PATH': '/', 'TRIAL_COOKIE_SECURE': '0',
        'SECRET_KEY': secrets.token_urlsafe(48),
    }
    forbidden = ('STRIPE_SECRET_KEY', 'STRIPE_PUBLISHABLE_KEY', 'STRIPE_WEBHOOK_SECRET',
                 'DEEPSEEK_API_KEY', 'QBOT_GEMINI_API_KEY', 'QBOT_OPENAI_API_KEY',
                 'REDIS_URL', 'COUPON_WEB_DIR', 'TRIAL_QBOT_PROXY_URL')
    for key in forbidden:
        patch.delenv(key, raising=False)
    for key, value in settings.items():
        patch.setenv(key, value)
    patch.syspath_prepend(str(REPO / 'apps/api'))
    patch.syspath_prepend(str(HERE))
    env = os.environ.copy()
    env['PYTHONPATH'] = os.pathsep.join([str(REPO / 'apps/api'), str(HERE),
                                         env.get('PYTHONPATH', '')])
    subprocess.run([sys.executable, str(HERE / 'prepare_template.py')], env=env, check=True,
                   capture_output=True, text=True)
    import trial_api
    return trial_api


def role(client, name):
    response = client.post('/api/v3/trial/role', json={'role': name})
    assert response.status_code == 200, response.text
    return {'Authorization': 'Bearer ' + response.json()['access_token']}


def test_recent_searches_are_scoped_to_the_trial_session(gateway):
    first, second = TestClient(gateway.app), TestClient(gateway.app)
    for client in (first, second):
        assert client.post('/api/v3/trial/session').status_code == 200
    owner, other = role(first, 'customer'), role(second, 'customer')
    save = '/api/v3/search-history'
    read = '/api/v3/get-search-history'
    entry = {'search_value': '壽司'}

    assert first.post(save, json=entry).status_code == 401
    assert second.post(save, headers=owner, json=entry).status_code == 401
    assert first.post(save, headers=owner, json=entry).status_code == 204
    assert first.get(read, headers=owner).json()['history'][0]['search_value'] == '壽司'
    assert second.get(read, headers=other).json()['history'] == []
    assert first.post('/api/v3/delete-search-history', headers=owner).status_code == 200
    assert first.get(read, headers=owner).json()['history'] == []


def test_browser_sessions_are_independent_and_complete_business_journey(gateway):
    a, b = TestClient(gateway.app), TestClient(gateway.app)
    assert a.post('/api/v3/trial/session').json()['reset'] is True
    assert b.post('/api/v3/trial/session').json()['reset'] is True
    assert a.post('/api/v3/trial/session').json()['reset'] is False
    assert a.get('/api/v3/home').status_code == 200  # anonymous browsing
    options = a.get('/api/v3/payment-options')
    assert options.status_code == 200 and options.json()['mode'] == 'demo'
    ac, bc = role(a, 'customer'), role(b, 'customer')
    assert b.get('/api/v3/me', headers=ac).status_code == 401
    claimed = a.post('/api/v3/new-favorite-coupon', params={'coupon_id': 1}, headers=ac)
    assert claimed.status_code == 200, claimed.text
    assert not b.get('/api/v3/get-favorite-coupons-list', headers=bc).json()['items']

    # Identical database IDs and request refs in two sessions must never hit
    # the same process-global mock-provider idempotency entry.
    provider_ids = []
    for client, customer in ((a, ac), (b, bc)):
        initial = client.get('/api/v3/package-details', params={'package_id': 1}).json()['package']['stock_left']
        created = client.post('/api/v3/packages/1/purchase', headers=customer,
                              json={'payment_method': 'card', 'quantity': 1, 'client_ref': 'same-ref'})
        assert created.status_code == 200, created.text
        order_id = created.json()['order']['id']
        paid = client.post(f'/api/v3/orders/{order_id}/demo-payment', headers=customer)
        assert paid.status_code == 200, paid.text
        item_id = paid.json()['order']['wallet_item_id']
        qr = client.post('/api/v3/store-scaned-qr-values', params={'wallet_item_id': item_id}, headers=customer)
        assert qr.status_code == 200, qr.text
        vendor = role(client, 'vendor')
        scan = client.post('/api/v3/new-scan-coupon', headers=vendor, json={'code': qr.json()['code']})
        assert scan.status_code == 200, scan.text
        report_path = '/api/v3/merchant/shops/1/dashboard'
        report_response = client.get(report_path, params={'days': 7}, headers=vendor)
        assert report_response.status_code == 200, report_response.text
        assert report_response.headers['cache-control'] == 'no-store'
        report = report_response.json()
        assert report['totals']['redemptions'] == report['totals']['redeemed_claims'] == 1
        assert report['totals']['gross_amount'] == 298
        assert report['top_offers'][0]['offer_type'] == 'package'
        assert sum(row['redemptions'] for row in report['weekly_trend']) == 1
        assert client.get(report_path, headers=customer).status_code == 403
        assert (b if client is a else a).get(report_path, headers=vendor).status_code == 401
        balance = client.get('/api/v3/merchant/connect/balance', params={'shop_id': 1}, headers=vendor)
        assert balance.status_code == 200, balance.text
        assert balance.json()['connect_mode'] == 'simulated'
        assert balance.json()['available'] == pytest.approx(268.2)
        entries = client.get('/api/v3/merchant/connect/ledger', params={'shop_id': 1}, headers=vendor)
        if entries.status_code == 200:
            provider_ids.append(entries.json())
        revoked = client.post(f"/api/v3/redemptions/{scan.json()['redemption_id']}/revoke", headers=vendor)
        assert revoked.status_code == 200, revoked.text
        refund = client.post(f'/api/v3/orders/{order_id}/refund', headers=customer, json={})
        assert refund.status_code == 200, refund.text
        assert refund.json()['refund']['status'] == 'refunded'
        details = client.get(f'/api/v3/orders/{order_id}', headers=customer).json()['order']
        assert details['wallet_status'] == 3
        assert client.get('/api/v3/package-details', params={'package_id': 1}).json()['package']['stock_left'] == initial

    # No cross-session stock/settlement or provider operation is shared.
    assert a.get('/api/v3/me', headers=bc).status_code == 401
    assert len(gateway.connect_gateway._SIM_TRANSFERS) >= 2
    keys = list(gateway.connect_gateway._SIM_IDEMPOTENCY)
    assert len({key.split(':', 1)[0] for key in keys if ':' in key}) >= 2


def test_trial_restricts_real_accounts_and_external_side_effects(gateway):
    client = TestClient(gateway.app)
    assert client.get('/api/v3/home').status_code == 401
    assert client.post('/api/v3/trial/session').status_code == 200
    assert client.post('/api/v3/new-register', json={}).status_code == 403
    assert client.post('/api/v3/login', json={}).status_code == 403
    assert client.get('/api/v3/_dev/otp').status_code == 403
    assert client.post('/api/v3/payments/webhook', json={}).status_code == 403
    assert client.post('/api/v3/merchant-files', content=b'data').status_code == 403
    assert client.post('/api/v3/qbot/chat', json={}).status_code == 503
    assert client.post('/api/v3/trial/role', json={'role': 'anything'}).status_code == 400
    assert client.post('/api/v3/trial/role', json={'role': 'admin'},
                       headers={'origin': 'https://other.example'}).status_code == 403
    assert client.post('/api/v3/trial/role', content=b'x' * 16385).status_code == 413


def test_expiry_resets_a_browser_without_touching_another(gateway, monkeypatch):
    a, b = TestClient(gateway.app), TestClient(gateway.app)
    a.post('/api/v3/trial/session')
    b.post('/api/v3/trial/session')
    a_token, b_token = role(a, 'customer'), role(b, 'customer')
    raw = a.cookies.get(gateway.COOKIE)
    sid, path = gateway._session_file(raw)
    # Expire only the first browser's file; no production or other trial data.
    old = gateway.time.time() - gateway.TTL - 10
    os.utime(path, (old, old))
    assert a.get('/api/v3/me', headers=a_token).status_code == 401
    assert a.post('/api/v3/trial/session').json()['reset'] is True
    assert a.get('/api/v3/me', headers=a_token).status_code == 401
    assert b.get('/api/v3/me', headers=b_token).status_code == 200


def test_restricted_coupon_requires_the_selected_branch(gateway):
    client = TestClient(gateway.app)
    client.post('/api/v3/trial/session')
    sid, path = gateway._session_file(client.cookies.get(gateway.COOKIE))
    engine, db = gateway._db(path)
    try:
        branch = gateway.models.Branch(shop_id=1, name='示例分店', address='示例地址')
        db.add(branch)
        db.flush()
        db.add(gateway.models.CouponBranch(coupon_id=1, branch_id=branch.id))
        db.commit()
        branch_id = branch.id
    finally:
        db.close()
        engine.dispose()
    branch_details = client.get('/api/v3/branch-details', params={'branch_id': branch_id})
    assert branch_details.status_code == 200, branch_details.text
    assert 1 in {coupon['id'] for coupon in branch_details.json()['coupons']}
    customer = role(client, 'customer')
    claimed = client.post('/api/v3/new-favorite-coupon', params={'coupon_id': 1}, headers=customer)
    assert claimed.status_code == 200, claimed.text
    item_id = claimed.json()['wallet_item_id']
    qr = client.post('/api/v3/store-scaned-qr-values', params={'wallet_item_id': item_id}, headers=customer)
    vendor = role(client, 'vendor')
    prepare = client.post('/api/v3/new-scan-coupon/prepare', headers=vendor, json={'code': qr.json()['code']})
    assert prepare.status_code == 200 and prepare.json()['branch_selection_required'] is True
    rejected = client.post('/api/v3/new-scan-coupon', headers=vendor, json={'code': qr.json()['code']})
    assert rejected.status_code == 400
    assert client.get(f'/api/v3/wallet/items/{item_id}/status', headers=customer).json()['status'] == 1
    prepare = client.post('/api/v3/new-scan-coupon/prepare', headers=vendor,
                          json={'code': qr.json()['code'], 'branch_id': branch_id})
    assert prepare.json()['can_redeem'] is True
    used = client.post('/api/v3/new-scan-coupon', headers=vendor,
        json={'code': qr.json()['code'], 'branch_id': branch_id, 'prepare_token': prepare.json()['prepare_token']})
    assert used.status_code == 200, used.text


def test_previous_process_cookie_is_invalidated(gateway, monkeypatch):
    client = TestClient(gateway.app)
    client.post('/api/v3/trial/session')
    customer = role(client, 'customer')
    monkeypatch.setattr(gateway, 'BOOT', '0' * 32)
    assert client.get('/api/v3/me', headers=customer).status_code == 401
    assert client.post('/api/v3/trial/session').json()['reset'] is True
    assert client.get('/api/v3/me', headers=customer).status_code == 401


def test_qbot_uses_only_the_existing_local_quota_gateway(gateway, monkeypatch):
    client = TestClient(gateway.app)
    client.post('/api/v3/trial/session')
    role(client, 'customer')
    calls = []
    class Response:
        status_code = 200
        def json(self):
            return {'reply': '來自現有服務'}
    class LocalProxy:
        def __init__(self, **kwargs):
            assert kwargs['trust_env'] is False
        async def __aenter__(self):
            return self
        async def __aexit__(self, *args):
            pass
        async def post(self, url, *, content, headers):
            calls.append((url, headers, content))
            return Response()
    monkeypatch.setattr(gateway, 'QBOT_URL', 'http://127.0.0.1:18760/api/v3/qbot/chat')
    monkeypatch.setattr(gateway.httpx, 'AsyncClient', LocalProxy)
    from app.models_packages import Package
    _, path = gateway._session_file(client.cookies.get(gateway.COOKIE))
    engine, db = gateway._db(path)
    try:
        package = db.query(Package).filter_by(person_count=2, status="active").first()
        package.package_price = 0.73
        package_id = package.id
        db.commit()
    finally:
        db.close()
        engine.dispose()
    prompt = {"message": "比較雙人套餐，總預算HK$1"}
    match = client.post("/api/v3/qbot/chat", json=prompt).json()
    assert [offer["id"] for offer in match["offers"]] == [package_id]
    assert "HK$0.73" in match["answer"]
    other = trial_browser(gateway)
    assert other.post("/api/v3/qbot/chat", json=prompt).json()["offers"] == []
    for _ in range(5):
        result = client.post('/api/v3/qbot/chat', json={'message': '優惠'})
        assert result.status_code == 200 and result.json()['reply'] == '來自現有服務'
    assert client.post('/api/v3/qbot/chat', json={'message': '優惠'}).status_code == 429
    assert client.post('/api/v3/qbot/chat', json=prompt).status_code == 200
    assert len(calls) == 5
    assert all(url == gateway.QBOT_URL and headers == {'Content-Type': 'application/json'}
               for url, headers, _ in calls)


def trial_browser(gateway):
    client = TestClient(gateway.app)
    assert client.post('/api/v3/trial/session').status_code == 200
    return client


def test_review_and_point_exchange_share_only_current_browser(gateway):
    a, b = trial_browser(gateway), trial_browser(gateway)
    customer = role(a, 'customer')
    other = role(b, 'customer')
    vendor = role(a, 'vendor')
    first_points = a.get('/api/v3/points', headers=customer).json()['balance']
    claim = a.post('/api/v3/new-favorite-coupon', params={'coupon_id': 1}, headers=customer)
    assert claim.status_code == 200, claim.text
    item = claim.json()['wallet_item_id']
    qr = a.post('/api/v3/store-scaned-qr-values', params={'wallet_item_id': item}, headers=customer)
    assert qr.status_code == 200, qr.text
    scanned = a.post('/api/v3/new-scan-coupon', headers=vendor, json={'code': qr.json()['code']})
    assert scanned.status_code == 200, scanned.text
    details = dict(wallet_item_id=item, taste=5, ambience=4, service=4, content='味道不錯')
    assert a.post('/api/v3/reviews', headers=vendor, json=details).status_code == 403
    assert a.post('/api/v3/reviews', headers=customer, json=dict(details, images=['file'])).status_code == 422
    review = a.post('/api/v3/reviews', headers=customer, json=details)
    assert review.status_code == 200, review.text
    mine = '/api/v3/reviews/mine'
    assert a.get(mine).status_code == 401
    assert a.get(mine, headers=vendor).status_code == 403
    reply = a.get(mine, headers=customer)
    assert reply.headers['cache-control'] == 'no-store'
    rows = reply.json()['reviews']
    row = next(row for row in rows if row['id'] == review.json()['review']['id'])
    assert row['content'] == '味道不錯'
    assert row['created_at'].endswith('Z')
    assert row['points_given'] is True
    assert set(row) == {'id', 'shop_name', 'content', 'created_at', 'overall', 'reply_text', 'points_given'}
    assert all(r['content'] != '味道不錯' for r in b.get(mine, headers=other).json()['reviews'])
    assert b.get(mine, headers=customer).status_code == 401
    before_exchange = review.json()['balance']
    assert before_exchange == first_points + 45
    assert a.post('/api/v3/reviews', headers=customer, json=details).status_code == 400
    assert a.get('/api/v3/points/exchange-options').status_code == 401
    assert a.get('/api/v3/points/exchange-options', headers=vendor).status_code == 403
    options = a.get('/api/v3/points/exchange-options', headers=customer)
    assert options.headers['cache-control'] == 'no-store'
    data = options.json()
    assert data['cost'] == 9
    coupon = data['coupons'][0]
    assert set(coupon) == {'id', 'coupon_name', 'shop_name'}
    exchanged = a.post('/api/v3/points/exchange', headers=customer, params={'coupon_id': coupon['id']})
    assert exchanged.status_code == 200, exchanged.text
    assert exchanged.json()['balance'] == before_exchange - data['cost']
    item_id = exchanged.json()['wallet_item_id']
    rows = a.get('/api/v3/get-favorite-coupons-list', headers=customer).json()['items']
    assert [(w['id'], w['source']) for w in rows if w['coupon_id'] == coupon['id']] == [
        (item_id, 'exchange')]
    txs = a.get('/api/v3/points', headers=customer).json()['transactions']
    assert [(t['ref_id'], t['delta']) for t in txs if t['reason'] == 'exchange'] == [
        (coupon['id'], -data['cost'])]
    assert b.get(f'/api/v3/wallet/items/{item_id}/status', headers=other).status_code == 404
    assert coupon not in a.get('/api/v3/points/exchange-options', headers=customer).json()['coupons']
    assert coupon in b.get('/api/v3/points/exchange-options', headers=other).json()['coupons']
    assert b.get('/api/v3/points/exchange-options', headers=customer).status_code == 401


def test_bargain_start_only_and_no_other_browser_persona(gateway):
    client = trial_browser(gateway)
    customer = role(client, 'customer')
    vendor = role(client, 'vendor')
    path = '/api/v3/bargain-campaigns/1/start'
    assert client.post(path, headers=vendor).status_code == 403
    result = client.post(path, headers=customer)
    assert result.status_code == 200, result.text
    session = result.json()['session']
    for action in ('help', 'purchase'):
        assert client.post(f"/api/v3/bargain-sessions/{session['id']}/{action}",
                           headers=customer).status_code == 403


def test_application_only_fixed_shop_choices_and_no_admin_role(gateway):
    client = trial_browser(gateway)
    customer = role(client, 'customer')
    vendor = role(client, 'vendor')
    target = '/api/v3/admin/merchant-applications'
    sample = {'shop_name': '海港小店'}
    assert client.post(target, json=sample).status_code == 401
    assert client.post(target, headers=vendor, json=sample).status_code == 403
    for extra in ({'contact_name': 'Name'}, {'br_file_id': 1}, {'phone': '12345678'}):
        assert client.post(target, headers=customer, json={**sample, **extra}).status_code == 422
    assert client.post(target, headers=customer, json={'shop_name': 'Other'}).status_code == 422
    result = client.post(target, headers=customer, json=sample)
    assert result.status_code == 201, result.text
    assert result.json()['application']['shop_name'] == sample['shop_name']
    assert client.get('/api/v3/merchant-applications/mine', headers=customer).status_code == 200
    assert client.get(target, headers=customer).status_code == 403
    assert client.post('/api/v3/trial/role', json={'role': 'admin'}).status_code == 400
    assert client.post('/api/v3/trial/role', json={'role': ['admin']}).status_code == 400
    assert client.post('/api/v3/merchant/connect/payouts', headers=vendor, json={}).status_code == 403
    assert client.get('/api/v3/merchant-files/1', headers=vendor).status_code == 403


def test_vendor_coupon_lifecycle_and_package_operations(gateway):
    client = trial_browser(gateway)
    customer = role(client, 'customer')
    vendor = role(client, 'vendor')
    from datetime import timedelta
    now = datetime.now(timezone.utc)
    dates = {'valid_from': (now - timedelta(hours=1)).isoformat(),
             'valid_to': (now + timedelta(days=7)).isoformat()}
    coupon = {'shop_id': 1, 'coupon_type': 'Discount', 'coupon_name': '新優惠',
              'cash_amount': 10, 'total': 12, **dates}
    for endpoint in ('add-coupon-preview', 'coupon-previewed'):
        route = '/api/v3/' + endpoint
        assert client.post(route, json=coupon, headers=customer).status_code == 403
        assert client.post(route, json={**coupon, 'image': '/uploads/a'}, headers=vendor).status_code == 422
        result = client.post(route, json=coupon, headers=vendor)
        assert result.status_code == 200, result.text
    coupon_id = result.json()['coupon']['id']
    assert client.post('/api/v3/assign-branches', headers=vendor, json={
        'coupon_id': coupon_id, 'branch_ids': []}).status_code == 200
    new = client.patch(f'/api/v3/vendor/coupons/{coupon_id}', headers=vendor, json={'name_en': 'Special'})
    assert new.status_code == 200, new.text

    payload = {'shop_id': 1, 'name': '二人套餐', 'original_price': 138,
               'package_price': 100, 'stock_total': 5, **dates}
    package = client.post('/api/v3/packages', headers=vendor, json=payload)
    assert package.status_code == 201, package.text
    pkg_id = package.json()['package']['id']
    edit = client.patch(f'/api/v3/vendor/packages/{pkg_id}', headers=vendor, json={'name_en': 'New menu'})
    assert edit.status_code == 200, edit.text
    assert client.patch(f'/api/v3/vendor/packages/{pkg_id}', headers=vendor, content=b'x' * 16385).status_code == 413

    # The template contains ordinary already-approved active listings.
    # Make no admin exception to force a newly submitted product live.
    for namespace in ('coupons', 'packages'):
        for action in ('pause', 'resume', 'unlist', 'submit'):
            route = f'/api/v3/vendor/{namespace}/1/{action}'
            changed = client.post(route, headers=vendor)
            assert changed.status_code == 200, changed.text
        assert client.post(f'/api/v3/vendor/{namespace}/1/approve', headers=vendor, json={}).status_code == 403


def test_real_trial_accepts_paid_coupon_actions_without_upload(gateway):
    client = trial_browser(gateway)
    vendor = role(client, 'vendor')
    now = datetime.now(timezone.utc)
    base = {
        'shop_id': 1, 'coupon_type': 'Price', 'coupon_name': 'Local test voucher #61',
        'sale_price': 88.5, 'regular_price': 125, 'discount_price': 105,
        'total': 2, 'refund_policy': 'non_refundable', 'valid_from': (now - timedelta(hours=1)).isoformat(),
        'valid_to': (now + timedelta(days=2)).isoformat(),
    }
    assert client.post('/api/v3/uploads/merchant-images', headers=vendor,
                       files={'files': ('test.webp', bytes([0]), 'image/webp')}).status_code == 403
    for suffix in ('add-coupon-preview','coupon-previewed'):
        path = '/api/v3/' + suffix
        assert client.post(path, headers=vendor,
                           json=dict(base, image='/uploads/merchant-images/existing.webp')).status_code == 422
        r = client.post(path, headers=vendor, json=dict(base, image=''))
        assert r.status_code == 200, r.text
    cid = r.json()['coupon']['id']
    details = client.get(f'/api/v3/vendor/coupons/{cid}', headers=vendor)
    assert details.status_code == 200
    coupon = details.json()['coupon']
    assert coupon['sale_price'] == 88.5 and coupon['regular_price'] == 125 and coupon['discount_price'] == 105
    edited = client.patch(f'/api/v3/vendor/coupons/{cid}', headers=vendor,
                          json={'coupon_name': 'Local updated test #61'})
    assert edited.status_code == 200, edited.text


@pytest.mark.parametrize('state', ['paid', 'future', 'expired', 'sold-out', 'paused', 'shop-unapproved', 'package'])
def test_exchange_options_and_write_reject_the_same_ineligible_coupon(gateway, state):
    from datetime import timedelta

    client = trial_browser(gateway)
    customer = role(client, 'customer')
    path = gateway._session_file(client.cookies.get(gateway.COOKIE))[1]
    data = client.get('/api/v3/points/exchange-options', headers=customer).json()
    coupon_id = data['coupons'][0]['id']
    engine, db = gateway._db(path)
    try:
        coupon = db.get(gateway.models.Coupon, coupon_id)
        today = datetime.now(timezone.utc).replace(tzinfo=None)
        if state == 'paid':
            coupon.sale_price = 1
        elif state == 'future':
            coupon.valid_from = today + timedelta(days=1)
        elif state == 'expired':
            coupon.valid_to = today - timedelta(days=1)
        elif state == 'sold-out':
            coupon.remaining = 0
        elif state == 'shop-unapproved':
            coupon.shop.is_approved = False
        elif state == 'package':
            coupon.kind = 'package'
        else:
            coupon.status = 'paused'
        db.commit()
    finally:
        db.close()
        engine.dispose()
    before = client.get('/api/v3/points', headers=customer).json()['balance']
    choices = client.get('/api/v3/points/exchange-options', headers=customer).json()
    assert coupon_id not in {row['id'] for row in choices['coupons']}
    assert client.post('/api/v3/points/exchange', params={'coupon_id': coupon_id},
                       headers=customer).status_code == 400
    assert client.get('/api/v3/points', headers=customer).json()['balance'] == before


def test_trial_seed_labels_are_neutral_without_overwriting_a_custom_name(gateway):
    client = trial_browser(gateway)
    customer = role(client, 'customer')
    vendor = role(client, 'vendor')
    for headers, label in ((customer, '顧客'), (vendor, '商戶')):
        profile = client.get('/api/v3/me', headers=headers).json()
        assert profile['name'] == profile['registered_name'] == label
    raw = client.cookies.get(gateway.COOKIE)
    _, session_path = gateway._session_file(raw)
    engine, db = gateway._db(session_path)
    try:
        db.query(gateway.models.User).filter_by(role='customer').one().name = 'Demo 用戶'
        db.query(gateway.models.User).filter_by(role='vendor').one().name = '海邊店主'
        db.commit()
    finally:
        db.close()
        engine.dispose()
    assert client.post('/api/v3/trial/session').json()['reset'] is False
    assert client.cookies.get(gateway.COOKIE) == raw
    for choice, label in (('customer', '顧客'), ('vendor', '海邊店主')):
        profile = client.get('/api/v3/me', headers=role(client, choice)).json()
        assert profile['name'] == profile['registered_name'] == label
    source = gateway.sqlite3.connect(f'file:{gateway.TEMPLATE}?mode=ro', uri=True)
    try:
        assert source.execute("SELECT name FROM users WHERE role='customer'").fetchone() == ('Demo 用戶',)
    finally:
        source.close()


def test_qbot_places_and_categories_use_current_catalog_without_model_proxy(gateway, monkeypatch):
    monkeypatch.setattr(gateway, 'QBOT_URL', None)
    client = TestClient(gateway.app)
    assert client.post('/api/v3/trial/session').status_code == 200

    def ask(message, **extra):
        response = client.post('/api/v3/qbot/chat', json={'message': message, **extra})
        assert response.status_code == 200, response.text
        return response.json()

    result = ask('旺角附近有咩火鍋套餐？')
    assert '直線距離' in result['answer']
    assert '示例' in result['answer']
    assert result['places']
    assert all(shop['has_packages'] for shop in result['places'])
    assert all(shop['distance_km'] <= 1.5 for shop in result['places'])
    assert result['places'][0]['shop_name'] == '蜀香麻辣火鍋城'
    assert [(offer['type'], offer['id']) for offer in result['offers']] == [('package', 2)]
    package = client.get('/api/v3/package-details', params={'package_id': 2}).json()['package']
    assert float(result['offers'][0]['price_hkd']) == package['package_price']

    prompt = ask('What shops are near me?', language='en')
    assert prompt['needs_location'] is True and not prompt['places']
    nearby = ask('What shops are near me?', language='en', location={'lat': 22.319, 'lng': 114.169})
    assert nearby['places'] and not nearby['needs_location']
    assert nearby['places'][0]['distance_km'] <= nearby['places'][-1]['distance_km']
    assert 'straight-line' in nearby['answer']
    follow_up = ask('有火鍋嗎？', history=[{'role': 'user', 'text': '旺角有咩商戶？'}])
    assert follow_up['places'][0]['shop_name'] == '蜀香麻辣火鍋城'

    shops = client.get('/api/v3/discover/shops', params={'category_id': 1}).json()
    assert shops['category']['name'] == '飲食'
    assert shops['shops'] and all(shop['category_id'] == 1 for shop in shops['shops'])
    shop_id = result['places'][0]['shop_id']
    assert client.get('/api/v3/shop-details', params={'shop_id': shop_id}).status_code == 200


def test_trial_review_helpful_limited_alert_and_vendor_members_are_isolated(gateway):
    a, b = trial_browser(gateway), trial_browser(gateway)
    customer_a, customer_b = role(a, 'customer'), role(b, 'customer')
    vendor_a = role(a, 'vendor')

    # Vendor can read shop members in its own trial session; customer & writes remain 403.
    assert a.get('/api/v3/admin/shops/1/members').status_code == 401
    assert a.get('/api/v3/admin/shops/1/members', headers=customer_a).status_code == 403
    members = a.get('/api/v3/admin/shops/1/members', headers=vendor_a)
    assert members.status_code == 200, members.text
    assert 'members' in members.json()
    assert a.post('/api/v3/admin/shops/1/members', headers=vendor_a, json={}).status_code == 403

    # Limited-time notification opt-in works inside the session without crossing sessions.
    alert = a.post('/api/v3/limited-time-notification?enabled=true', headers=customer_a)
    assert alert.status_code == 200, alert.text
    assert alert.json()['limited_time_notification'] is True

    # Helpful vote on a visible review is scoped strictly to the current browser session.
    reviews = a.get('/api/v3/shops/1/reviews', headers=customer_a).json().get('reviews', [])
    if reviews:
        rid = reviews[0]['id']
        before = reviews[0].get('helpful_count', 0)
        voted = a.post(
            f'/api/v3/reviews/{rid}/helpful',
            headers=customer_a,
            json={'helpful': True},
        )
        assert voted.status_code == 200, voted.text
        assert voted.json()['helpful_count'] == before + 1
        other_reviews = b.get('/api/v3/shops/1/reviews', headers=customer_b).json().get('reviews', [])
        other_row = next(r for r in other_reviews if r['id'] == rid)
        assert other_row.get('helpful_count', 0) == before


def test_trial_session_one_rtt_bootstrap_mints_isolated_token_without_breaking_plain_session(gateway):
    plain = trial_browser(gateway)
    plain_resp = plain.post('/api/v3/trial/session')
    assert plain_resp.status_code == 200
    assert set(plain_resp.json().keys()) == {'mode', 'reset', 'expires_after_minutes'}

    fast = trial_browser(gateway)
    boot = fast.post('/api/v3/trial/session?bootstrap=customer')
    assert boot.status_code == 200, boot.text
    payload = boot.json()
    assert payload['mode'] == 'simulated'
    assert payload['reset'] is False
    token = payload['bootstrap_token']
    profile = payload['bootstrap_profile']
    assert isinstance(token, str) and len(token) > 20
    assert profile['role'] == 'customer'
    assert isinstance(profile['id'], int) and profile['id'] > 0

    # Bootstrapped token immediately authenticates in the same browser session without a second /trial/role RTT.
    me = fast.get('/api/v3/me', headers={'Authorization': f'Bearer {token}'})
    assert me.status_code == 200, me.text
    assert me.json()['id'] == profile['id']
    assert me.json()['role'] == 'customer'

    # Token remains strictly bound to its own trial session cookie and cannot cross into plain browser.
    cross = plain.get('/api/v3/me', headers={'Authorization': f'Bearer {token}'})
    assert cross.status_code in (401, 403)


def test_v34_trial_qbot_personalized_points_and_zero_provider_fallbacks(gateway, monkeypatch):
    monkeypatch.setattr(gateway, 'QBOT_URL', None)
    client = TestClient(gateway.app)
    boot = client.post('/api/v3/trial/session?bootstrap=customer').json()
    headers = {'Authorization': f"Bearer {boot['bootstrap_token']}"}

    # Claiming a free coupon in this isolated session credits Q Points that Q仔 reads directly on points_check
    home = client.get('/api/v3/home', headers=headers).json()
    free_coupons = [
        c for c in home.get('featured_coupons', [])
        if float(c.get('sale_price') or 0) == 0
    ]
    if free_coupons:
        client.post(f"/api/v3/claim-coupon?coupon_id={free_coupons[0]['id']}", headers=headers)

    pts = client.post('/api/v3/qbot/chat', headers=headers, json={'message': '我有幾多積分？'})
    assert pts.status_code == 200, pts.text
    assert isinstance(pts.json()['points_balance'], int)
    assert 'Q Points' in pts.json()['answer']

    overview = client.post('/api/v3/qbot/chat', headers=headers, json={'message': '有咩優惠'})
    assert overview.status_code == 200, overview.text
    assert len(overview.json()['offers']) >= 1

    claim_help = client.post('/api/v3/qbot/chat', headers=headers, json={'message': '點樣領取優惠券'})
    assert claim_help.status_code == 200, claim_help.text
    assert 'Q Wallet' in claim_help.json()['answer']

    gift_help = client.post('/api/v3/qbot/chat', headers=headers, json={'message': '套餐點樣轉贈俾朋友'})
    assert gift_help.status_code == 200, gift_help.text
    assert '轉贈好友' in gift_help.json()['answer']


def test_v51_trial_session_bound_etag_304_and_bargain_concierge(gateway, monkeypatch):
    monkeypatch.setattr(gateway, 'QBOT_URL', None)
    unauthed = TestClient(gateway.app)
    # Without a trial session cookie, even If-None-Match: * must return 401 (never 304)
    assert unauthed.get('/api/v3/get-area-list', headers={'If-None-Match': '*'}).status_code == 401

    a = trial_browser(gateway)
    b = trial_browser(gateway)
    for route in ('/api/v3/get-area-list', '/api/v3/get-category-list', '/api/v3/new-filter-details', '/api/v3/app-config'):
        first = a.get(route)
        assert first.status_code == 200, first.text
        etag_a = first.headers.get('etag')
        assert etag_a and etag_a.startswith('W/"')
        assert first.headers.get('cache-control') == 'private, no-cache'

        reval = a.get(route, headers={'If-None-Match': etag_a})
        assert reval.status_code == 304
        assert reval.content == b''

        # Session B must NOT match Session A's ETag (strict per-session ETag salting)
        cross = b.get(route, headers={'If-None-Match': etag_a})
        assert cross.status_code == 200
        assert cross.headers.get('etag') != etag_a

    # Live bargain start in Session A is reflected immediately in Q仔 my_bargains_concierge
    cust_a = role(a, 'customer')
    started = a.post('/api/v3/bargain-campaigns/1/start', headers=cust_a)
    assert started.status_code == 200, started.text
    bg_status = a.post('/api/v3/qbot/chat', headers=cust_a, json={'message': '我發起嘅砍價進度'})
    assert bg_status.status_code == 200, bg_status.text
    assert bg_status.json()['action_route'] == '/bargain'
    assert '進行中 1 場' in bg_status.json()['answer']
