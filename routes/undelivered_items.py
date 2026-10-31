"""Missing product routes backed by native Supabase transactions."""
from flask import Blueprint
from services import undelivered_sql
undelivered_items_bp=Blueprint('undelivered_items',__name__,template_folder='templates')

@undelivered_items_bp.get('/customer/<customer_id>/undelivered/<int:product_index>/inventory')
def inventory_options(customer_id,product_index):
    return undelivered_sql.options(customer_id,product_index)

@undelivered_items_bp.post('/customer/<customer_id>/undelivered/<int:product_index>')
def create_undelivered_record(customer_id,product_index):
    return undelivered_sql.mutation('create',customer_id=customer_id,product_index=product_index)

@undelivered_items_bp.get('/undelivered_items')
@undelivered_items_bp.get('/undelivered-products')
def undelivered_items_page():
    return undelivered_sql.page()

@undelivered_items_bp.get('/undelivered_items/data')
def undelivered_items_data():
    return undelivered_sql.listing()

@undelivered_items_bp.post('/undelivered_items/<record_id>/send-to-inventory')
def send_to_inventory(record_id):
    return undelivered_sql.mutation('send',record_id)

@undelivered_items_bp.post('/undelivered_items/<record_id>/inventory-update')
def inventory_update(record_id):
    return undelivered_sql.mutation('inventory_update',record_id)

@undelivered_items_bp.post('/undelivered_items/<record_id>/status')
@undelivered_items_bp.post('/undelivered_items/<record_id>/mark_delivered')
def mark_undelivered_delivered(record_id):
    return undelivered_sql.mutation('status',record_id)

@undelivered_items_bp.get('/undelivered_items/count_due')
def undelivered_items_count_due():
    return undelivered_sql.counts()
