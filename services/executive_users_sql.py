"""Supabase-backed executive user administration primitives."""
from __future__ import annotations

from datetime import datetime, timezone
import secrets
from typing import Any

import bcrypt

def _table():
    from db import get_supabase_admin
    return get_supabase_admin().table("users")


def _rows() -> list[dict[str, Any]]:
    return list(_table().select("*").order("name").order("username").execute().data or [])


def _primary(row: dict[str, Any]) -> bool:
    return not bool(row.get("is_role_profile"))


def _active(row: dict[str, Any]) -> bool:
    status = str(row.get("status") or row.get("employment_status") or "Active").lower()
    return status not in {"not active", "inactive", "disabled"} and row.get("is_active") is not False and not row.get("account_locked")


def list_page(*, role: str = "", branch: str = "", status: str = "", search: str = "", page: int = 1, page_size: int = 12) -> dict[str, Any]:
    rows = [r for r in _rows() if _primary(r)]
    if role:
        rows = [r for r in rows if str(r.get("role") or "").lower() == role]
    if branch:
        rows = [r for r in rows if str(r.get("branch") or "") == branch]
    if status:
        want = status.lower()
        rows = [r for r in rows if ("active" if _active(r) else "not active") == want]
    if search:
        q = search.lower()
        rows = [r for r in rows if any(q in str(r.get(k) or "").lower() for k in ("name", "username", "phone", "email"))]
    total = len(rows)
    start = max(page - 1, 0) * page_size
    visible = rows[start:start + page_size]
    out = [{
        "id": str(r.get("_id")), "name": r.get("name") or "Unknown",
        "username": r.get("username") or "", "role": str(r.get("role") or "unknown").lower(),
        "branch": r.get("branch") or "Unassigned", "status": "Active" if _active(r) else "Not Active",
        "image_url": r.get("image_url") or "",
    } for r in visible]
    counts = {k: 0 for k in ("admin", "manager", "agent", "executive", "inventory", "customer_support", "hr", "accounting", "unknown")}
    for r in rows if (role or branch or status or search) else [x for x in _rows() if _primary(x)]:
        key = str(r.get("role") or "unknown").lower()
        counts[key] = counts.get(key, 0) + 1
    branches = sorted({str(r.get("branch")) for r in _rows() if _primary(r) and r.get("branch")})
    return {"rows": out, "total": total, "role_counts": counts, "branches": branches, "activity_tracking": False}


def agents_for_manager(manager_id: str, *, search: str = "", status: str = "", page: int = 1, page_size: int = 10) -> dict[str, Any]:
    rows = [r for r in _rows() if str(r.get("role") or "").lower() == "agent" and str(r.get("manager_id") or "") == str(manager_id)]
    if search:
        q = search.lower()
        rows = [r for r in rows if q in str(r.get("name") or "").lower() or q in str(r.get("phone") or "").lower()]
    if status == "active":
        rows = [r for r in rows if _active(r)]
    elif status == "not_active":
        rows = [r for r in rows if not _active(r)]
    total = len(rows)
    start = max(page - 1, 0) * page_size
    return {"rows": rows[start:start + page_size], "total": total,
            "total_active": sum(1 for r in rows if _active(r)),
            "total_not_active": sum(1 for r in rows if not _active(r))}


def create_user(data: dict[str, Any]) -> dict[str, Any]:
    username = str(data.get("username") or "").strip()
    password = str(data.get("password") or "")
    role = str(data.get("role") or "").strip().lower()
    if not username or not password or not role:
        raise ValueError("Username, password, and role are required.")
    existing = _table().select("_id").eq("username", username).limit(1).execute().data or []
    if existing:
        raise ValueError("Username already exists.")
    user_id = secrets.token_hex(12)
    now = datetime.now(timezone.utc).isoformat()
    row = {
        "_id": user_id, "username": username,
        "password": bcrypt.hashpw(password.encode(), bcrypt.gensalt(rounds=12)).decode(),
        "role": role, "primary_role": role, "primary_user_id": user_id,
        "account_group_id": user_id, "name": str(data.get("name") or username).strip(),
        "phone": str(data.get("phone") or "").strip(), "email": str(data.get("email") or "").strip(),
        "gender": str(data.get("gender") or "").strip(), "branch": str(data.get("branch") or "").strip(),
        "position": str(data.get("position") or "").strip(), "location": str(data.get("location") or "").strip(),
        "start_date": data.get("start_date") or None, "image_url": data.get("image_url") or None,
        "status": str(data.get("status") or "Active"), "assets": [], "custom_fields": [],
        "date_registered": now, "created_at": now, "updated_at": now,
        "employment_status": str(data.get("status") or "Active"), "is_active": True,
    }
    result = _table().insert(row).execute().data or []
    return dict(result[0] if result else row)


def create_agent(data: dict[str, Any], manager_id: str) -> dict[str, Any]:
    payload = dict(data)
    payload["role"] = "agent"
    row = create_user(payload)
    # Manager-created agents are immediately usable by the SQL authentication path.
    # Keep this payload limited to columns present in the base users schema.
    update = {"manager_id": str(manager_id), "status": "Active", "employment_status": "Active"}
    result = _table().update(update).eq("_id", str(row["_id"])).execute().data or []
    row.update(update)
    if result:
        row.update(result[0])
    return row

