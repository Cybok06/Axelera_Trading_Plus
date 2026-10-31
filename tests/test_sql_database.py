from types import SimpleNamespace
from unittest.mock import MagicMock

import pytest

from services.sql_database import SQLDatabase, UnmigratedDatabaseOperation


def test_named_references_are_lazy_and_use_the_supabase_client():
    client = MagicMock()
    database = SQLDatabase(client)
    assert database['users'].name == database.users.name == 'users'
    client.table.assert_not_called()
    table = database['users']
    table.select('_id').eq('_id', 'user-id').execute()
    client.table.assert_called_once_with('users')
    client.table.return_value.select.assert_called_once_with('_id')


def test_index_declarations_never_execute_import_time_schema_changes():
    client = MagicMock()
    database = SQLDatabase(client)
    name = database.users.create_index([('username', 1)], unique=True)
    declaration = database.pending_indexes[('users', name)]
    assert declaration.unique and declaration.keys == (('username', 1),)
    client.table.assert_not_called()
    client.rpc.assert_not_called()


def test_unconverted_queries_fail_instead_of_returning_fake_data():
    client = MagicMock()
    client.table.return_value = SimpleNamespace(select=MagicMock())
    with pytest.raises(UnmigratedDatabaseOperation, match='users.find_one'):
        SQLDatabase(client).users.find_one({'username': 'cybok'})


def test_scoped_suite_table_declaration_works_without_database_io():
    from services.manager_suite_scope import scoped_db
    client = MagicMock()
    scoped = scoped_db(SQLDatabase(client))
    table = scoped['users']
    assert table.name == 'users'
    client.table.assert_not_called()
