from flask import Blueprint, render_template, request, redirect, url_for, flash, session
from flask_login import current_user
from datetime import datetime

todo_bp = Blueprint('todo', __name__)

@todo_bp.route('/todo', methods=['GET', 'POST'])
def todo_list():
    # Determine logged in user from current_user (agent) or session (manager/admin)
    from services import agent_auxiliary_sql
    return agent_auxiliary_sql.todo_page()

@todo_bp.route('/todo/complete/<task_id>', methods=['POST'])
def complete_task(task_id):
    from services import agent_auxiliary_sql
    return agent_auxiliary_sql.todo_update(task_id)

@todo_bp.route('/todo/delete/<task_id>', methods=['POST'])
def delete_task(task_id):
    from services import agent_auxiliary_sql
    return agent_auxiliary_sql.todo_update(task_id,delete=True)
