# Agent migration progress

The agent migration is **in progress**. This document records prepared code separately from database deployment and runtime verification.

## Prepared in the current change

- Native reporting service and SQL aggregation for CRM analysis, HTML/CSV reports, sales history, commission account and closed-card history. Financial summaries use the full owned dataset; detail lists have explicit limits/pagination.
- Assigned complaint listing/search and status updates. SQL verifies the active agent, locks the assigned complaint and appends status history atomically. Repeated identical status updates do not duplicate history.
- Agent profile and login logs use the authenticated identity and Supabase. Old session ID precedence and document-driver imports are removed from these route modules.
- Dashboard target progress, full-day grouped payment listing, customer SUSU totals and saved receipt tracking have native queries. Daily payment groups now have page navigation.
- Agent payroll routes read only the signed-in employee's approved/paid payroll entries. Wages and deductions also require the employee ownership filter. These are new normalized tables; existing Mongo payroll data has not been imported and HR publishing still needs migration.
- Printer permission service uses native reads and an executive-only, audited permission mutation. The executive printer-management routes still need conversion.
- Broadened Origin/Sec-Fetch-Site checks cover agent complaint/task/todo and shared attendance/activity mutation paths.
- Removed obsolete document helpers from the converted agent dashboard, reporting, complaint, closed-card, payroll and sales-history modules.

## Database deployment pending

The Supabase MCP tools were unavailable during this change. These migrations are **prepared locally and have not been applied or executed against PostgreSQL**:

1. `supabase/migrations/20261030010000_agent_reporting.sql`
2. `supabase/migrations/20261030011000_agent_payroll_targets.sql`

Apply them in order through Supabase MCP after reconnecting project `nnqmlvwatuduzaitlbay`. Then execute `tests/sql/agent_reporting.sql`; its fixtures roll back. Confirm service-only grants and authenticated ownership checks. Do not deploy the new route code ahead of its migrations: those routes depend on the new functions/tables. Confirm the earlier migrations are already applied before these two.

New agent tables are private in schema `Axelera-Trading-Plus`, use RLS, and expose service-only invoker views/functions. Agent identity comes from server authentication; callers cannot submit a different agent ID to broaden access.

## Remaining agent scope

The following shared workflows are still required before calling the agent migration complete:

- `routes/attendance.py`, `services/work_time.py`: workday transitions, schedules, leave requests/policy checks and summaries.
- `routes/activities.py`: daily activity CRUD and employee activity history.
- `routes/cards_tracker.py`: agent card balances and consumption, including consistency with card transfers/sales.
- `routes/product_cards.py`, `services/product_cards_service.py`: agent product-card overview and linked consumption.
- `routes/completed_cards.py`: agent completed-card listing, analytics, export and SQL delivery confirmation hook.
- `routes/undelivered_items.py`: missing products, due counts and the shared manager/inventory lifecycle.
- `routes/activations.py`, `routes/activation_leads.py`, `services/activation_groups.py`: agent RSVP, activation groups/runtime, scoped customer registration and lead ownership.
- `hr_backend/staff_loans.py`: self-service loan listing and its shared HR loan/repayment writers.
- Task, commission, target, payroll and complaint creators in manager/admin/HR modules must publish to the same normalized SQL tables. Converting agent readers alone does not migrate these producers.
- Review task pagination, todo retry payload consistency, receipt pending counts and historical-data import. Verify all menu links and browser flows with actual SQL fixtures after applying migrations.

Files such as `agent.py`, `agents_report.py`, `assigned_products.py` and `agent_lead.py` appear in the broad static audit but include manager/inventory/admin or legacy workflows. Determine their actual registered routes and role guards before treating them as agent-menu features. The broad audit is a source inventory, not proof of runtime reachability.

## Verification

Run the Flask contract/regression tests:

```powershell
python -m pytest tests/test_agent_inventory_sql.py tests/test_executive_dashboard_sql.py tests/test_sql_database.py tests/test_supabase_connection.py tests/test_login_performance.py tests/test_account_access.py -q --disable-warnings
```

These tests mock Supabase persistence and cover page rendering, authenticated actor selection, cross-agent rejection, complete totals versus truncated detail rows, origin checks and the absence of document calls/imports in converted route modules. They do not substitute for the pending PostgreSQL transaction tests or browser verification.

Rerun `python scripts/audit_supabase_migration.py` to refresh the file inventory after subsequent changes.
