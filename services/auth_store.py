"""SQL authentication persistence, independent from the remaining MongoDB modules."""
from datetime import datetime, timezone


def uses_supabase_auth():
    """Authentication always uses Supabase; retained for existing callers."""
    return True


def _table(name):
    from db import get_supabase_admin
    return get_supabase_admin().table(name)


def _document(row):
    if not row:
        return None
    doc = dict(row)
    for key in ("date_registered", "updated_at", "created_at"):
        if isinstance(doc.get(key), str):
            value = datetime.fromisoformat(doc[key].replace("Z", "+00:00"))
            # Existing application date comparisons use naive UTC datetimes.
            doc[key] = value.astimezone(timezone.utc).replace(tzinfo=None) if value.tzinfo else value
    return doc


def find_user(user_id):
    rows = _table("users").select("*").eq("_id", str(user_id)).limit(1).execute().data
    return _document(rows[0]) if rows else None


def login_candidates(username):
    rows = (_table("users").select("*").eq("username", username)
            .order("date_registered").order("_id").execute().data)
    return [_document(row) for row in rows]


def linked_profiles(doc):
    group = str(doc.get("account_group_id") or doc.get("primary_user_id") or doc["_id"])
    rows = (_table("users").select("*").eq("account_group_id", group)
            .order("date_registered").order("_id").execute().data)
    # Membership uses explicit group IDs, never a shared username alone.
    return [_document(row) for row in rows] or [doc]


def update_password(user_id, password_hash):
    _table("users").update({
        "password": password_hash, "updated_at": datetime.now(timezone.utc).isoformat(),
    }).eq("_id", str(user_id)).execute()


def _json_value(value):
    if isinstance(value, datetime):
        value = value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value
        return value.isoformat()
    if isinstance(value, dict):
        return {key: _json_value(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [_json_value(item) for item in value]
    return value


def record_login(document):
    data = _json_value(document)
    _table("login_logs").insert({
        "user_id": str(data["user_id"]),
        "username": data.get("username"),
        "role": data.get("role"),
        "timestamp": data["timestamp"],
        "details": {key: value for key, value in data.items()
                    if key not in {"user_id", "username", "role", "timestamp"}},
    }).execute()
