"""Agent CRM analytics backed by Supabase."""
from flask import Blueprint, render_template
from services import agent_reports_sql
analysis_bp = Blueprint('analysis', __name__)

@analysis_bp.route('/')
def analysis_dashboard():
    agent_reports_sql.identity()
    return render_template('analysis.html')

@analysis_bp.route('/report_data')
def report_data():
    return agent_reports_sql.analysis()
