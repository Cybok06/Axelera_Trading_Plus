"""Agent customer registration and image uploads via Supabase."""
from flask import Blueprint, jsonify
from flask_login import login_required
from services import agent_pages_sql
from services.sql_images import upload

customer_bp = Blueprint('customer', __name__)

@customer_bp.get('/register')
@login_required
def register_customer():
    return agent_pages_sql.register_page()

@customer_bp.post('/upload_image')
@login_required
def upload_customer_image():
    return jsonify(upload())

@customer_bp.post('/add')
@login_required
def add_customer():
    return agent_pages_sql.register_customer()
