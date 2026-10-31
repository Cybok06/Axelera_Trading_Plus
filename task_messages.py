"""Task routes using normalized Supabase records."""
from flask import Blueprint, jsonify
from services import task_management_sql
task_messages_bp=Blueprint('task_messages',__name__)

@task_messages_bp.route('/tasks', methods=['GET', 'POST'])
def manager_tasks():
    return task_management_sql.page('manager')

@task_messages_bp.route('/tasks/customers/<agent_id>')
def get_customers_for_agent(agent_id):
    return jsonify(task_management_sql.customers(agent_id))
