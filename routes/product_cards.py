from __future__ import annotations

from flask import Blueprint, jsonify, render_template, request

from login import role_required, get_current_identity
from services import agent_cards_sql


product_cards_bp = Blueprint("product_cards", __name__)


@product_cards_bp.get("/executive/product-cards")
@role_required("executive")
def executive_product_cards_page():
    return render_template("product_cards/executive.html")


@product_cards_bp.get("/manager/product-cards")
@role_required("manager")
def manager_product_cards_page():
    return render_template("product_cards/manager.html")


@product_cards_bp.get("/agent/product-cards")
@role_required("agent")
def agent_product_cards_page():
    return render_template("product_cards/agent.html")


@product_cards_bp.get("/api/product-cards/executive/overview")
@role_required("executive")
def executive_product_cards_overview():
    return jsonify(agent_cards_sql.overview())


@product_cards_bp.post("/api/product-cards/executive/save")
@role_required("executive")
def executive_product_cards_save():
    return agent_cards_sql.mutation('save')


@product_cards_bp.post("/api/product-cards/executive/transfer")
@role_required("executive")
def executive_product_cards_transfer():
    return agent_cards_sql.mutation('transfer')


@product_cards_bp.get("/api/product-cards/manager/overview")
@role_required("manager")
def manager_product_cards_overview():
    return jsonify(agent_cards_sql.overview())


@product_cards_bp.post("/api/product-cards/manager/transfer")
@role_required("manager")
def manager_product_cards_transfer():
    return agent_cards_sql.mutation('transfer')


@product_cards_bp.get("/api/product-cards/agent/overview")
@role_required("agent")
def agent_product_cards_overview():
    return jsonify(agent_cards_sql.overview())
