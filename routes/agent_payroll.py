"""Agent payroll endpoints backed by relational Supabase tables."""
from flask import Blueprint
from services import agent_payroll_sql
agent_payroll_bp = Blueprint('agent_payroll',__name__,template_folder='../templates')

@agent_payroll_bp.get('/agent/payroll')
def agent_payroll_home():
    return agent_payroll_sql.home()

@agent_payroll_bp.get('/agent/payroll/months')
def agent_payroll_months():
    return agent_payroll_sql.months()

@agent_payroll_bp.get('/agent/payroll/month/<month>')
def agent_month_payroll(month):
    return agent_payroll_sql.monthly(month)

@agent_payroll_bp.get('/agent/payroll/history')
def agent_payroll_history():
    return agent_payroll_sql.history()

@agent_payroll_bp.get('/agent/payroll/deductions')
def agent_payroll_deductions():
    return agent_payroll_sql.deductions()

@agent_payroll_bp.get('/agent/payroll/wages_tips')
def agent_get_wages_tips():
    return agent_payroll_sql.wages()
