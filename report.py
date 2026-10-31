"""Agent reports and CSV exports backed by Supabase."""
from flask import Blueprint
from services import agent_reports_sql
report_bp = Blueprint('report', __name__)

@report_bp.route('/reports')
def reports():
    return agent_reports_sql.report()

@report_bp.route('/download_report')
def download_report():
    return agent_reports_sql.report(download=True)
