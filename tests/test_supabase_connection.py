"""Connection configuration tests; never contact a live database."""
import importlib.util
from pathlib import Path
from unittest.mock import MagicMock

import pytest


def load_connection(monkeypatch, *, secret='sb_secret_test', publishable=None):
    import dotenv
    import supabase
    monkeypatch.setattr(dotenv, 'load_dotenv', lambda *args, **kwargs: False)
    for name in ('SUPABASE_SECRET_KEY', 'SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_KEY', 'SUPABASE_PUBLISHABLE_KEY'):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv('SUPABASE_URL', 'https://test.supabase.co')
    if secret is not None:
        monkeypatch.setenv('SUPABASE_SECRET_KEY', secret)
    if publishable:
        monkeypatch.setenv('SUPABASE_KEY', publishable)
    factory = MagicMock(side_effect=lambda *a, **kw: MagicMock())
    monkeypatch.setattr(supabase, 'create_client', factory)
    spec = importlib.util.spec_from_file_location('supabase_connection_test', Path('db.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module, factory


def test_connection_reuses_backend_client_and_does_not_query_at_startup(monkeypatch):
    module, factory = load_connection(monkeypatch)
    assert module.db.client is module.client is module.supabase is module.get_supabase_admin()
    assert module.get_supabase() is module.supabase
    factory.assert_called_once()
    assert factory.call_args.kwargs['options'].persist_session is False
    module.supabase.table.return_value.execute.assert_not_called()


@pytest.mark.parametrize('secret', [None, 'sb_publishable_not_a_server_key'])
def test_backend_fails_without_private_credentials(monkeypatch, secret):
    with pytest.raises(RuntimeError, match='SUPABASE_SECRET_KEY|server-only'):
        load_connection(monkeypatch, secret=secret, publishable='sb_publishable_fixture')


def test_public_client_is_separate_and_cannot_use_server_key(monkeypatch):
    module, factory = load_connection(monkeypatch, publishable='sb_publishable_fixture')
    assert module.get_supabase_public() is not module.supabase
    assert factory.call_args.args[1] == 'sb_publishable_fixture'
    module.get_supabase_public.cache_clear()
    monkeypatch.setenv('SUPABASE_KEY', 'sb_secret_not_for_browser')
    with pytest.raises(RuntimeError, match='publishable'):
        module.get_supabase_public()


def test_authentication_cannot_select_another_backend(monkeypatch):
    from services.auth_store import uses_supabase_auth
    monkeypatch.setenv('AUTH_DATABASE_BACKEND', 'mongodb')
    assert uses_supabase_auth() is True
