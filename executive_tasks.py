"""Task routes using normalized Supabase records."""
from flask import Blueprint, jsonify
from services import task_management_sql
executive_task_bp=Blueprint('executive_task',__name__)

@executive_task_bp.route('/executive/tasks', methods=['GET', 'POST'])
def executive_tasks():
    return task_management_sql.page('executive')

@executive_task_bp.route('/executive/tasks/get_users/<role>')
def executive_get_users(role):
    return jsonify(task_management_sql.recipients('executive',role))

@executive_task_bp.route('/executive/tasks/branches/<user_id>')
def executive_get_branch(user_id):
    return task_management_sql.branch('executive',user_id)

@executive_task_bp.route('/executive/tasks/upload_image', methods=['POST'])
def upload_executive_image():
    task_management_sql.actor('executive')
    from services.sql_images import upload
    return jsonify(dict(upload(),success=True))
