# Executive dashboard SQL migration

The initial executive dashboard, insights, product insights, today's KPIs,
weekly expense categories, and its closed-card summary read PostgreSQL through
`services/executive_dashboard_sql.py`. These routes require an executive or
admin identity. Sales exclude withdrawals, expenses include approved records,
and daily boundaries use Africa/Accra.

Migration `supabase/migrations/20261029015640_executive_dashboard.sql` creates:

- `Axelera-Trading-Plus.customers`
- `Axelera-Trading-Plus.customer_purchases` (one row per purchase)
- `Axelera-Trading-Plus.payments`
- `Axelera-Trading-Plus.manager_expenses`
- `Axelera-Trading-Plus.card_closures`
- `Axelera-Trading-Plus.activity_logs`

The backend executes `public.executive_dashboard_snapshot` and
`public.executive_closed_cards_summary` RPCs. Both are security-invoker functions
restricted to `service_role`. Business tables have RLS and no public policies.
The activity-log API view also preserves caller permissions and underlying RLS.

Historical business records have not been copied from the previous database.
An empty-workspace notice appears until business rows exist. Totals reflect
actual SQL records; no fallback reads or fabricated values are used.

This migration does not convert the separate today-live page, every legacy
chart/export endpoint, sidebar counters, or the write workflows in other
modules. Unsupported legacy operations now return HTTP 503 with a user-facing
unavailable message and log the specific operation for migration work.

Validation covers local route contracts and role checks, live authenticated
dashboard reads, and SQL calculations using temporary rows in a transaction
that is rolled back. Those calculations cover decimal payment sums, withdrawal
exclusion, expense approvals, purchase quantities and explicit totals, hourly
boundaries, and closed-card totals.
