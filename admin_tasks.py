"""Task routes using normalized Supabase records."""
from flask import Blueprint, jsonify
from services import task_management_sql
admin_task_bp=Blueprint('admin_task',__name__)

@admin_task_bp.route('/admin/tasks', methods=['GET', 'POST'])
def admin_tasks():
    return task_management_sql.page('admin')

@admin_task_bp.route('/admin/tasks/get_users/<role>')
def get_users_by_role(role):
    return jsonify(task_management_sql.recipients('admin',role))

@admin_task_bp.route('/admin/tasks/branches/<user_id>')
def get_branch_for_user(user_id):
    return task_management_sql.branch('admin',user_id)
