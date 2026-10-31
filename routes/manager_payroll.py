from __future__ import annotations

from datetime import datetime
from typing import Any, Dict, List

from bson import ObjectId
from flask import Blueprint, flash, jsonify, redirect, render_template, request, session, url_for

from db import db

manager_payroll_bp = Blueprint("manager_payroll", __name__, url_prefix="/manager/payroll")

users_col = db["users"]
payrolls_col = db["payrolls"]

EDITABLE_STATUSES = {"Draft", "Rejected", "Sent Back"}


def _ensure_indexes() -> None:
    try:
        payrolls_col.create_index([("manager_id", 1), ("payroll_month", 1)], unique=True)
        payrolls_col.create_index([("payroll_month", 1), ("status", 1), ("updated_at", -1)])
        users_col.create_index([("manager_id", 1), ("role", 1)])
    except Exception:
        pass


_ensure_indexes()


def _now() -> datetime:
    return datetime.utcnow()


def _money(value: Any) -> float:
    try:
        if value is None or value == "":
            return 0.0
        return round(max(0.0, float(value)), 2)
    except Exception:
        return 0.0


def _oid(value: Any) -> ObjectId | None:
    try:
        return ObjectId(str(value))
    except Exception:
        return None


def _iso(value: Any) -> str:
    return value.isoformat() if isinstance(value, datetime) else ""


def _normalize_month(month: str) -> str:
    month = (month or "").strip()[:7]
    if len(month) != 7 or month[4] != "-":
        raise ValueError("Invalid month format. Use YYYY-MM.")
    year = int(month[:4])
    mon = int(month[5:7])
    if year < 2000 or year > 2100 or mon < 1 or mon > 12:
        raise ValueError("Invalid month.")
    return month


def _month_label(month: str) -> str:
    try:
        y, m = month.split("-")
        names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return f"{names[int(m) - 1]} {y}"
    except Exception:
        return month or ""


def _require_manager():
    manager_id = session.get("manager_id")
    oid = _oid(manager_id)
    if not oid:
        flash("Access denied. Please log in as a manager.", "danger")
        return None
    manager = users_col.find_one({"_id": oid})
    if not manager or (manager.get("role") or "").lower() != "manager":
        flash("Access denied. Manager not found.", "danger")
        return None
    return manager


def _agents_under_manager(manager_oid: ObjectId) -> List[Dict[str, Any]]:
    return list(
        users_col.find(
            {"role": "agent", "manager_id": manager_oid, "status": {"$ne": "Inactive"}},
            {"_id": 1, "name": 1, "branch": 1, "image_url": 1, "status": 1},
        ).sort("name", 1)
    )


def _gross(item: Dict[str, Any]) -> float:
    return _money(
        _money(item.get("base_salary"))
        + _money(item.get("commission"))
        + _money(item.get("bonus"))
        + _money(item.get("allowance"))
        + _money(item.get("other_pay"))
        + _money(item.get("tips_amount"))
    )


def _item_with_totals(item: Dict[str, Any]) -> Dict[str, Any]:
    clean = dict(item)
    clean["base_salary"] = _money(clean.get("base_salary"))
    clean["commission"] = _money(clean.get("commission"))
    clean["bonus"] = _money(clean.get("bonus"))
    clean["allowance"] = _money(clean.get("allowance"))
    clean["other_pay"] = _money(clean.get("other_pay"))
    clean["tips_amount"] = _money(clean.get("tips_amount"))
    clean["gross_pay"] = _gross(clean)
    clean["deduction_amount"] = _money(clean.get("deduction_amount"))
    clean["deduction_reason"] = (clean.get("deduction_reason") or "").strip()
    clean["net_pay"] = _money(clean["gross_pay"] - clean["deduction_amount"])
    clean["manager_note"] = (clean.get("manager_note") or "").strip()
    clean["hr_note"] = (clean.get("hr_note") or "").strip()
    clean["status"] = clean.get("status") or "Draft"
    return clean


def _legacy_to_item(agent: Dict[str, Any], previous: Dict[str, Any] | None = None) -> Dict[str, Any]:
    previous = previous or {}
    gross = _money(previous.get("manager_amount") if "manager_amount" in previous else previous.get("gross_pay"))
    return _item_with_totals(
        {
            "agent_id": str(agent.get("_id") or previous.get("agent_id") or ""),
            "agent_name": previous.get("agent_name") or agent.get("name") or "Agent",
            "branch_name": previous.get("branch_name") or previous.get("agent_branch") or agent.get("branch") or "",
            "base_salary": previous.get("base_salary", gross),
            "commission": previous.get("commission", 0),
            "bonus": previous.get("bonus", 0),
            "allowance": previous.get("allowance", 0),
            "other_pay": previous.get("other_pay", 0),
            "tips_amount": previous.get("tips_amount", 0),
            "deduction_amount": previous.get("deduction_amount", 0),
            "deduction_reason": previous.get("deduction_reason", ""),
            "manager_note": previous.get("manager_note", ""),
            "hr_note": previous.get("hr_note", ""),
            "status": previous.get("status", "Draft"),
            "approved_at": previous.get("approved_at"),
        }
    )


def _totals(items: List[Dict[str, Any]]) -> Dict[str, Any]:
    total_gross = sum(_money(i.get("gross_pay")) for i in items)
    total_deductions = sum(_money(i.get("deduction_amount")) for i in items)
    total_net = sum(_money(i.get("net_pay")) for i in items)
    return {
        "submitted_total": _money(total_gross),
        "final_total": _money(total_gross),
        "net_final_total": _money(total_net),
        "total_gross_pay": _money(total_gross),
        "total_deductions": _money(total_deductions),
        "total_net_pay": _money(total_net),
        "agent_count": len(items),
        "edited_count": sum(1 for i in items if _money(i.get("deduction_amount")) > 0 or i.get("hr_note")),
    }


def _batch_fields(manager: Dict[str, Any], month: str, items: List[Dict[str, Any]], status: str) -> Dict[str, Any]:
    totals = _totals(items)
    return {
        "manager_id": str(manager["_id"]),
        "manager_name": manager.get("name") or "Manager",
        "branch_id": str(manager.get("branch_id") or ""),
        "branch_name": manager.get("branch") or "",
        "payroll_month": month,
        "total_agents": totals["agent_count"],
        "total_gross_pay": totals["total_gross_pay"],
        "total_deductions": totals["total_deductions"],
        "total_net_pay": totals["total_net_pay"],
        "totals": totals,
        "status": status,
    }


def _serialize_payroll(payroll: Dict[str, Any] | None, month: str) -> Dict[str, Any]:
    if not payroll:
        return {
            "id": None,
            "status": "Draft",
            "payroll_month": month,
            "month_label": _month_label(month),
            "submitted_at": "",
            "reviewed_at": "",
            "hr_comment": "",
            "totals": _totals([]),
        }
    return {
        "id": str(payroll["_id"]),
        "status": payroll.get("status") or "Draft",
        "payroll_month": payroll.get("payroll_month") or month,
        "month_label": _month_label(payroll.get("payroll_month") or month),
        "submitted_at": _iso(payroll.get("submitted_at")),
        "reviewed_at": _iso(payroll.get("reviewed_at") or payroll.get("hr_action_at")),
        "hr_comment": payroll.get("hr_comment") or "",
        "totals": payroll.get("totals") or _totals(payroll.get("items") or []),
    }


@manager_payroll_bp.route("", methods=["GET"])
def payroll_home():
    from services import payroll_management_sql
    return payroll_management_sql.home()


@manager_payroll_bp.route("/month/<month>", methods=["GET"])
def payroll_month_payload(month):
    from services import payroll_management_sql
    return payroll_management_sql.monthly(month)


@manager_payroll_bp.route("/save", methods=["POST"])
def payroll_save():
    from services import payroll_management_sql
    return payroll_management_sql.mutation('save')


@manager_payroll_bp.route("/submit", methods=["POST"])
def payroll_submit():
    from services import payroll_management_sql
    return payroll_management_sql.mutation('submit')


@manager_payroll_bp.route("/history", methods=["GET"])
def payroll_history():
    from services import payroll_management_sql
    return payroll_management_sql.history()


@manager_payroll_bp.route("/attention-count", methods=["GET"])
def payroll_attention_count():
    from services import payroll_management_sql
    return payroll_management_sql.count()


@manager_payroll_bp.route("/details/<payroll_id>", methods=["GET"])
def payroll_details(payroll_id):
    from services import payroll_management_sql
    return payroll_management_sql.details(payroll_id)
