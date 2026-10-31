"""Staff debt register. Original figures and repayment entries are immutable."""
from datetime import date, datetime, timezone
from decimal import Decimal, InvalidOperation
from uuid import UUID
from bson import ObjectId
from flask import Blueprint, jsonify, request, render_template, abort
from pymongo.errors import DuplicateKeyError
from db import db
from services.manager_suite_scope import scoped_db

db = scoped_db(db)
from login import get_current_identity

staff_loans_bp = Blueprint("staff_loans", __name__)
MANAGEMENT = {"hr", "admin", "executive"}

def suite_manager(user):
    return user.get('role') == 'manager' and (
        request.path.startswith('/hr/') or request.headers.get('X-Manager-Suite') == 'hr'
    )

def identity(management=False):
    user = get_current_identity()
    if not user.get("is_authenticated") or not user.get("user_id"):
        abort(401)
    if user.get("role") not in (MANAGEMENT if management else MANAGEMENT | {"agent", "manager"}) and not suite_manager(user):
        abort(403)
    if suite_manager(user):
        from services.manager_suite_scope import manager_scope
        manager_scope(db)
    return user

def money(value):
    try:
        amount = Decimal(str(value))
        if not amount.is_finite() or amount < 0 or amount > Decimal("100000000") or amount != amount.quantize(Decimal("0.01")):
            raise ValueError()
        return int(amount * 100)
    except (InvalidOperation, ValueError, TypeError):
        raise ValueError("Enter a non-negative amount with at most two decimal places.")

def text(value, label, required=False, limit=1000):
    if not isinstance(value, str):
        raise ValueError(label + " must be text.")
    value = value.strip()
    if len(value) > limit or (required and not value):
        raise ValueError(label + " is required and must be within " + str(limit) + " characters.")
    return value

def day(value):
    try:
        return date.fromisoformat(value).isoformat()
    except (ValueError, TypeError):
        raise ValueError("Enter a valid date.")

def oid(value):
    try:
        return ObjectId(value)
    except Exception:
        raise ValueError("Invalid employee or loan identifier.")

def token(value):
    try:
        return str(UUID(value))
    except (ValueError, TypeError, AttributeError):
        raise ValueError("A valid request identifier is required.")

def actor(user):
    return {"user_id": user["user_id"], "name": user.get("name", "Staff"), "role": user["role"]}

def public(doc):
    result = dict(doc)
    result["id"] = str(result.pop("_id"))
    for key in ("principal_cents", "total_cents", "company_cents", "remaining_cents"):
        result[key.replace("_cents", "")] = result.pop(key) / 100
    result["paid"] = result["principal"] - result["remaining"]
    result["status"] = "Settled" if result["remaining"] == 0 else "Overdue" if result["due_date"] < date.today().isoformat() else "Open"
    result["payments"] = [{**p, "amount": p["amount_cents"] / 100} for p in result.get("payments", [])]
    result.pop("request_id", None)
    return result

@staff_loans_bp.errorhandler(ValueError)
def bad_request(error):
    return jsonify(error=str(error)), 400

@staff_loans_bp.route("/hr/staff-loans")
@staff_loans_bp.route("/admin/staff-loans")
@staff_loans_bp.route("/executive/staff-loans")
def management_page():
    user = identity(True)
    if request.path.split("/")[1] != user["role"] and not (request.path.startswith('/hr/') and suite_manager(user)):
        abort(403)
    if user["role"] == "hr" or suite_manager(user):
        return render_template("hr_pages/hr_shell.html", hr_content_template="staff_loans_content.html", loan_management=True)
    return render_template("staff_loans_page.html", loan_role=user["role"], loan_management=True)

@staff_loans_bp.get("/staff-loans")
def employee_page():
    user = identity()
    return render_template("staff_loans_page.html", loan_role=user["role"], loan_management=False)

@staff_loans_bp.get("/api/staff-loans/employees")
def employees():
    from services import staff_loans_sql
    return staff_loans_sql.employees()

@staff_loans_bp.get("/api/staff-loans")
@staff_loans_bp.get("/api/staff-loans/mine")
def listing():
    from services import staff_loans_sql
    return staff_loans_sql.listing()

@staff_loans_bp.post("/api/staff-loans")
def create():
    from services import staff_loans_sql
    return staff_loans_sql.mutation()

@staff_loans_bp.post("/api/staff-loans/<loan_id>/payments")
def payment(loan_id):
    from services import staff_loans_sql
    return staff_loans_sql.mutation(loan_id)
