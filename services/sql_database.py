"""Named Supabase table references and explicit deferred index declarations.

This module does not translate document queries or provide another database
connection. Table lookups are lazy; actual operations use the Supabase API.
"""
import logging
from dataclasses import dataclass


logger = logging.getLogger(__name__)


class UnmigratedDatabaseOperation(RuntimeError):
    """A caller still needs conversion to a native Supabase query."""


@dataclass(frozen=True)
class DeferredIndex:
    table: str
    name: str
    keys: tuple
    unique: bool


class SQLTable:
    def __init__(self, database, name):
        self.database = database
        self.name = name

    def create_index(self, keys, **options):
        """Record declarations for migration review; never run import-time DDL."""
        keys = ((keys, 1),) if isinstance(keys, str) else tuple(tuple(key) for key in keys)
        name = options.get('name') or '_'.join(f'{key}_{direction}' for key, direction in keys)
        spec = DeferredIndex(self.name, name, keys, bool(options.get('unique', False)))
        self.database.pending_indexes[(self.name, name)] = spec
        logger.debug('SQL index declaration deferred: %s.%s', self.name, name)
        return name

    def __getattr__(self, operation):
        builder = self.database.client.table(self.name)
        try:
            return getattr(builder, operation)
        except AttributeError:
            raise UnmigratedDatabaseOperation(
                f'{self.name}.{operation} needs conversion to a Supabase SQL query.'
            ) from None


class SQLDatabase:
    """A registry of Supabase tables supporting named and attribute lookup."""
    def __init__(self, client):
        self.client = client
        self.name = 'Axelera-Trading-Plus'
        self.pending_indexes = {}

    def __getitem__(self, name):
        if not isinstance(name, str) or not name:
            raise ValueError('A non-empty SQL table name is required.')
        return SQLTable(self, name)

    def __getattr__(self, name):
        if name.startswith('_'):
            raise AttributeError(name)
        return self[name]

    def get_collection(self, name):
        """Legacy table-reference spelling; the result is always a SQL table."""
        return self[name]

    def table(self, name):
        return self.client.table(name)

    def rpc(self, *args, **kwargs):
        return self.client.rpc(*args, **kwargs)
