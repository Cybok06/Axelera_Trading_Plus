"""Activation routes backed by native Supabase services."""
from functools import wraps
from flask import Blueprint, jsonify, redirect, render_template, request, url_for, current_app
from login import get_current_identity
activations_bp=Blueprint('activations',__name__)

def _json_error(message,code=400):
    return jsonify(ok=False,message=message),code

def _require_roles(*roles: str):
    def decorator(fn):
        @wraps(fn)
        def wrapped(*args, **kwargs):
            ident = get_current_identity()
            if not ident.get("is_authenticated"):
                if request.path.startswith("/api/"):
                    return _json_error("Unauthorized", 401)
                return redirect(url_for("login.login", next=request.path))

            role = (ident.get("role") or "").lower()
            if roles and role not in roles:
                if request.path.startswith("/api/"):
                    return _json_error("Forbidden", 403)
                return "Forbidden", 403
            return fn(*args, **kwargs)

        return wrapped

    return decorator

@activations_bp.post("/api/activations")
@_require_roles("admin")
def api_create_activation():
    from services import activations_sql
    return activations_sql.mutation('create')

@activations_bp.get("/api/activations")
@_require_roles("admin", "manager", "agent")
def api_list_activations():
    from services import activations_sql
    return activations_sql.listing()

@activations_bp.get("/api/activations/alerts")
@_require_roles("admin", "manager", "agent")
def api_activations_alerts():
    from services import activations_sql
    return activations_sql.alerts()

@activations_bp.get("/api/activations/<activation_id>")
@_require_roles("admin", "manager", "agent")
def api_activation_details(activation_id: str):
    from services import activations_sql
    return activations_sql.details(activation_id)

@activations_bp.patch("/api/activations/<activation_id>")
@_require_roles("admin")
def api_edit_activation(activation_id: str):
    from services import activations_sql
    return activations_sql.mutation('edit',activation_id)

@activations_bp.patch("/api/activations/<activation_id>/close")
@_require_roles("admin")
def api_close_activation(activation_id: str):
    from services import activations_sql
    return activations_sql.mutation('close',activation_id)

@activations_bp.patch("/api/activations/<activation_id>/cancel")
@_require_roles("admin")
def api_cancel_activation(activation_id: str):
    from services import activations_sql
    return activations_sql.mutation('cancel',activation_id)

@activations_bp.patch("/api/activations/<activation_id>/start")
@_require_roles("admin")
def api_start_activation(activation_id: str):
    from services import activations_sql
    return activations_sql.mutation('start',activation_id)

@activations_bp.patch("/api/activations/<activation_id>/end")
@_require_roles("admin")
def api_end_activation(activation_id: str):
    from services import activations_sql
    return activations_sql.mutation('end',activation_id)

@activations_bp.delete("/api/activations/<activation_id>")
@_require_roles("admin")
def api_delete_activation(activation_id: str):
    from services import activations_sql
    return activations_sql.mutation('delete',activation_id)

@activations_bp.post("/api/activations/<activation_id>/request-going")
@_require_roles("agent", "manager")
def api_request_going(activation_id: str):
    from services import activations_sql
    return activations_sql.mutation('request',activation_id)

@activations_bp.get("/api/activations/<activation_id>/my-rsvp")
@_require_roles("agent", "manager")
def api_my_rsvp(activation_id: str):
    from services import activations_sql
    return activations_sql.rsvp(activation_id)

@activations_bp.get("/api/activations/<activation_id>/requests")
@_require_roles("admin")
def api_requests_list(activation_id: str):
    from services import activations_sql
    return activations_sql.people(activation_id,requests=True)

@activations_bp.get("/api/activations/<activation_id>/leader")
@_require_roles("admin")
def api_activation_leader_get(activation_id: str):
    from services import activations_sql
    return activations_sql.leader(activation_id)

@activations_bp.get("/api/activations/<activation_id>/leader-runtime")
@_require_roles("admin", "manager", "agent")
def api_activation_leader_runtime(activation_id: str):
    from services import activations_sql
    return activations_sql.runtime(activation_id)

@activations_bp.patch("/api/activations/<activation_id>/leader")
@_require_roles("admin")
def api_activation_leader_set(activation_id: str):
    from services import activations_sql
    return activations_sql.mutation('leader',activation_id)

@activations_bp.post("/api/activations/<activation_id>/leader-location")
@_require_roles("agent", "manager")
def api_activation_leader_location_post(activation_id: str):
    from services import activations_sql
    return activations_sql.mutation('location',activation_id)

@activations_bp.get("/api/activations/<activation_id>/leader-location")
@_require_roles("admin")
def api_activation_leader_location_get(activation_id: str):
    from services import activations_sql
    return activations_sql.locations(activation_id)

@activations_bp.get("/admin/activations/<activation_id>/leader-location-data")
@_require_roles("admin")
def admin_activation_leader_location_data(activation_id: str):
    from services import activations_sql
    return activations_sql.locations(activation_id)

@activations_bp.post("/api/activations/<activation_id>/leader/customers/<customer_id>/mark-taken")
@_require_roles("agent", "manager")
def api_activation_leader_mark_customer_taken(activation_id: str, customer_id: str):
    from services import activations_sql
    return activations_sql.mutation('money_taken',activation_id,customer_id=customer_id)

@activations_bp.patch("/api/activations/<activation_id>/requests/<user_id>/approve")
@_require_roles("admin")
def api_request_approve(activation_id: str, user_id: str):
    from services import activations_sql
    return activations_sql.mutation('approve',activation_id,user_id=user_id)

@activations_bp.patch("/api/activations/<activation_id>/requests/<user_id>/reject")
@_require_roles("admin")
def api_request_reject(activation_id: str, user_id: str):
    from services import activations_sql
    return activations_sql.mutation('reject',activation_id,user_id=user_id)

@activations_bp.get("/api/activations/<activation_id>/going")
@_require_roles("admin", "manager", "agent")
def api_going_list(activation_id: str):
    from services import activations_sql
    return activations_sql.people(activation_id)

@activations_bp.post("/api/activations/<activation_id>/rsvp")
@_require_roles("agent", "manager")
def api_rsvp_alias(activation_id: str):
    return api_request_going(activation_id)

@activations_bp.get("/admin/activations")
@_require_roles("admin")
def admin_activations_page():
    return render_template("activations_admin_list.html")

@activations_bp.get("/admin/activations/new")
@_require_roles("admin")
def admin_activations_new_page():
    return render_template("activations_admin_new.html", debug_mode=bool(current_app.debug))

@activations_bp.get("/admin/activations/<activation_id>")
@_require_roles("admin")
def admin_activations_detail_page(activation_id: str):
    from services import activations_sql
    return activations_sql.admin_page(activation_id,'activations_admin_detail.html')

@activations_bp.get("/admin/activations/<activation_id>/leader-tracking")
@_require_roles("admin")
def admin_activation_leader_tracking_page(activation_id: str):
    from services import activations_sql
    return activations_sql.admin_page(activation_id,'activations_admin_leader_tracking.html')

@activations_bp.get("/admin/activations/<activation_id>/leader-runtime")
@_require_roles("admin")
def admin_activation_leader_runtime_page(activation_id: str):
    from services import activations_sql
    return activations_sql.runtime(activation_id,page=True)

@activations_bp.get("/agent/activations")
@_require_roles("agent")
def agent_activations_page():
    return render_template("activations_role_list.html", role_label="Agent", role_base="agent")

@activations_bp.get("/agent/activations/my-group")
@_require_roles("agent")
def agent_my_group_page():
    return redirect(url_for("activations.agent_activations_page"))

@activations_bp.get("/manager/activations")
@_require_roles("manager")
def manager_activations_page():
    return render_template("activations_role_list.html", role_label="Manager", role_base="manager")

@activations_bp.get("/activation/<activation_id>/leader-runtime")
@_require_roles("agent", "manager")
def activation_leader_runtime_page(activation_id: str):
    from services import activations_sql
    return activations_sql.runtime(activation_id,page=True)
