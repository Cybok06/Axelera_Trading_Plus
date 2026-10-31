"""Supabase-only clients for AXELERA TRADING PLUS.

The backend uses a server-only key. Public clients must be requested explicitly.
Importing this module creates clients but makes no database queries.
"""
import os
from functools import lru_cache
from pathlib import Path

from dotenv import load_dotenv
from supabase import Client, create_client
from supabase.client import ClientOptions
from services.sql_database import SQLDatabase


load_dotenv(Path(__file__).resolve().with_name(".env"))


def _setting(name: str) -> str:
    return os.environ.get(name, "").strip()


def _project_url() -> str:
    url = _setting("SUPABASE_URL")
    if not url:
        raise RuntimeError("Set SUPABASE_URL to connect to Supabase.")
    return url


@lru_cache(maxsize=1)
def get_supabase() -> Client:
    """Return the shared backend client. Never expose its key to a browser."""
    key = _setting("SUPABASE_SECRET_KEY") or _setting("SUPABASE_SERVICE_ROLE_KEY")
    if not key:
        raise RuntimeError("Set SUPABASE_SECRET_KEY for backend database access.")
    if key.startswith("sb_publishable_"):
        raise RuntimeError("Backend database access requires a server-only Supabase key.")
    return create_client(_project_url(), key, options=ClientOptions(
        schema="public", auto_refresh_token=False, persist_session=False,
    ))


# Existing SQL authentication code uses this name for the same backend client.
get_supabase_admin = get_supabase


@lru_cache(maxsize=1)
def get_supabase_public() -> Client:
    """Return a separate publishable-key client subject to table RLS policies."""
    key = _setting("SUPABASE_PUBLISHABLE_KEY") or _setting("SUPABASE_KEY")
    if not key:
        raise RuntimeError("Set SUPABASE_PUBLISHABLE_KEY for public Supabase access.")
    if key.startswith("sb_secret_"):
        raise RuntimeError("Public database access must use a publishable Supabase key.")
    if not key.startswith("sb_publishable_"):
        raise RuntimeError("Public database access requires an sb_publishable_ key.")
    return create_client(_project_url(), key, options=ClientOptions(
        schema="public", auto_refresh_token=False, persist_session=False,
    ))


supabase: Client = get_supabase()
# All exported connections and table builders below are Supabase objects.
# Callers must use .table(), .select(), .eq(), and .execute().
db = SQLDatabase(supabase)
client: Client = supabase
users_table = supabase.table("users")
tasks_table = supabase.table("tasks")
# Preserve import names while their callers are converted to SQL queries.
users_collection = users_table
tasks_collection = tasks_table
