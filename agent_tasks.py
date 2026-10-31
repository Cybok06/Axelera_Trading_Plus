from flask import Blueprint, render_template, request, redirect, url_for, flash, jsonify
from flask_login import login_required, current_user
from datetime import datetime

# Collections

agent_tasks_bp = Blueprint('agent_tasks', __name__)

@agent_tasks_bp.route('/agent/tasks')
@agent_tasks_bp.route('')
@login_required
def view_tasks():
    from services import agent_auxiliary_sql
    return agent_auxiliary_sql.task_page()

@agent_tasks_bp.route('/agent/tasks/count')
@agent_tasks_bp.route('/count')
@login_required
def pending_task_count():
    from services.agent_auxiliary_sql import summary
    return jsonify(count=summary()['pending_tasks'])

@agent_tasks_bp.route('/agent/tasks/<task_id>/status', methods=['POST'])
@agent_tasks_bp.route('/<task_id>/status', methods=['POST'])
@login_required
def update_task_status(task_id):
    from services import agent_auxiliary_sql
    return agent_auxiliary_sql.task_update(task_id)

@agent_tasks_bp.route('/agent/tasks/<task_id>/complete', methods=['POST'])
@agent_tasks_bp.route('/<task_id>/complete', methods=['POST'])
@login_required
def mark_task_complete(task_id):
    from services import agent_auxiliary_sql
    return agent_auxiliary_sql.task_update(task_id,complete=True)
