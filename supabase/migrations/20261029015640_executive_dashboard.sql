create table "Axelera-Trading-Plus".customers (
    _id text primary key,
    name text not null,
    agent_id text,
    manager_id text,
    date_registered timestamptz not null default now(),
    lead_registered_at timestamptz,
    lead_converted_at timestamptz,
    metadata jsonb not null default '{}'::jsonb
);
create index customers_lead_registered_idx on "Axelera-Trading-Plus".customers ((coalesce(lead_registered_at, date_registered)));
create index customers_lead_converted_idx on "Axelera-Trading-Plus".customers (lead_converted_at);

create table "Axelera-Trading-Plus".customer_purchases (
    _id text primary key,
    customer_id text not null references "Axelera-Trading-Plus".customers (_id),
    product_id text,
    product_name text not null,
    purchase_date date not null,
    quantity numeric(18,4) not null default 1 check (quantity > 0),
    unit_price numeric(18,2) not null default 0,
    explicit_total numeric(18,2),
    total_price numeric(18,2) generated always as (coalesce(explicit_total, quantity * unit_price)) stored,
    metadata jsonb not null default '{}'::jsonb
);
create index purchases_customer_idx on "Axelera-Trading-Plus".customer_purchases (customer_id);
create index purchases_date_idx on "Axelera-Trading-Plus".customer_purchases (purchase_date);

create table "Axelera-Trading-Plus".payments (
    _id text primary key,
    customer_id text references "Axelera-Trading-Plus".customers (_id),
    agent_id text,
    manager_id text,
    date date not null,
    created_at timestamptz not null default now(),
    payment_type text,
    amount numeric(18,2) not null,
    metadata jsonb not null default '{}'::jsonb
);
create index payments_date_idx on "Axelera-Trading-Plus".payments (date);
create index payments_customer_idx on "Axelera-Trading-Plus".payments (customer_id);
create index payments_created_idx on "Axelera-Trading-Plus".payments (created_at);

create table "Axelera-Trading-Plus".manager_expenses (
    _id text primary key,
    manager_id text,
    created_at timestamptz not null default now(),
    status text not null,
    category text,
    amount numeric(18,2) not null,
    metadata jsonb not null default '{}'::jsonb
);
create index expenses_status_created_idx on "Axelera-Trading-Plus".manager_expenses (status, created_at);

create table "Axelera-Trading-Plus".card_closures (
    _id text primary key,
    customer_id text references "Axelera-Trading-Plus".customers (_id),
    by_user text,
    closed_at timestamptz not null,
    kept_amount numeric(18,2) not null default 0,
    forfeited_amount numeric(18,2) not null default 0,
    image_url text,
    metadata jsonb not null default '{}'::jsonb
);
create index closures_closed_idx on "Axelera-Trading-Plus".card_closures (closed_at);
create index closures_customer_idx on "Axelera-Trading-Plus".card_closures (customer_id);

create table "Axelera-Trading-Plus".activity_logs (
    id uuid primary key default gen_random_uuid(),
    user_id text not null,
    timestamp timestamptz not null default now(),
    action text not null,
    details jsonb not null default '{}'::jsonb
);
create index activity_user_timestamp_idx on "Axelera-Trading-Plus".activity_logs (user_id, timestamp desc);

-- Only the Flask backend can access business records and dashboard RPCs.
alter table "Axelera-Trading-Plus".customers enable row level security;
alter table "Axelera-Trading-Plus".customer_purchases enable row level security;
alter table "Axelera-Trading-Plus".payments enable row level security;
alter table "Axelera-Trading-Plus".manager_expenses enable row level security;
alter table "Axelera-Trading-Plus".card_closures enable row level security;
alter table "Axelera-Trading-Plus".activity_logs enable row level security;
revoke all on all tables in schema "Axelera-Trading-Plus" from public, anon, authenticated;
grant select, insert, update, delete on "Axelera-Trading-Plus".customers,
    "Axelera-Trading-Plus".customer_purchases, "Axelera-Trading-Plus".payments,
    "Axelera-Trading-Plus".manager_expenses, "Axelera-Trading-Plus".card_closures to service_role;
grant select, insert on "Axelera-Trading-Plus".activity_logs to service_role;
create view public.activity_logs with (security_invoker = true) as
    select * from "Axelera-Trading-Plus".activity_logs;
revoke all on public.activity_logs from public, anon, authenticated;
grant select, insert on public.activity_logs to service_role;

create function public.executive_dashboard_snapshot(p_today date, p_range text default 'today')
returns jsonb language sql stable security invoker
set search_path = '' as $$
with bounds as (
    select p_today as today, date_trunc('week', p_today)::date as week,
           date_trunc('month', p_today)::date as month,
           case p_range when 'week' then date_trunc('week',p_today)::date
                when 'month' then date_trunc('month',p_today)::date else p_today end as first,
           case p_range when 'week' then date_trunc('week',p_today)::date + 6 else p_today end as last
), sales as (
    select * from "Axelera-Trading-Plus".payments where payment_type is distinct from 'WITHDRAWAL'
), expenses as (
    select *, (created_at at time zone 'Africa/Accra')::date as day
    from "Axelera-Trading-Plus".manager_expenses where status = 'Approved'
), daily_sales as (
    select date, sum(amount) as amount from sales group by date
), daily_expenses as (
    select day, sum(amount) as amount from expenses group by day
), month_days as (
    select day::date as day from bounds,
    lateral generate_series(month::timestamp, today::timestamp, interval '1 day') day
), categories as (
    select coalesce(category,'Uncategorized') as category, sum(amount) as total
    from expenses, bounds where day >= week and day < week + 7
    group by coalesce(category,'Uncategorized') order by total desc limit 10
), managers as (
    select s.manager_id, coalesce(u.name,'Unknown') as manager_name,
           coalesce(u.branch,'') as branch, sum(s.amount) as amount, count(*) as count
    from sales s cross join bounds b left join "Axelera-Trading-Plus".users u on u._id = s.manager_id
    where s.date between b.first and b.last
    group by s.manager_id,u.name,u.branch order by amount desc, s.manager_id limit 10
), agents as (
    select s.agent_id, coalesce(u.name,'Unknown') as agent_name,
           sum(s.amount) as amount, count(*) as count, count(distinct s.customer_id) as customers
    from sales s cross join bounds b left join "Axelera-Trading-Plus".users u on u._id = s.agent_id
    where s.date between b.first and b.last
    group by s.agent_id,u.name order by amount desc,s.agent_id limit 10
), selected_purchases as (
    select p.*, c.name as customer_name, coalesce(u.name,'Agent') as agent_name
    from "Axelera-Trading-Plus".customer_purchases p
    join "Axelera-Trading-Plus".customers c on c._id = p.customer_id
    left join "Axelera-Trading-Plus".users u on u._id = c.agent_id
    cross join bounds b where p.purchase_date between b.first and b.last
), top_products as (
    select product_name as name, sum(quantity) as units, sum(total_price) as revenue
    from selected_purchases group by product_name order by units desc,product_name limit 8
), recent_products as (
    select customer_name, agent_name, product_name, quantity as units, total_price as total, purchase_date
    from selected_purchases order by purchase_date desc,_id desc limit 10
)
select jsonb_build_object(
    'summary', jsonb_build_object(
        'total_customers',(select count(*) from "Axelera-Trading-Plus".customers),
        'total_products_sold',(select count(*) from "Axelera-Trading-Plus".customer_purchases),
        'business_records',(select count(*) from "Axelera-Trading-Plus".customers)+(select count(*) from "Axelera-Trading-Plus".payments)+(select count(*) from "Axelera-Trading-Plus".manager_expenses)),
    'raw_kpis', jsonb_build_object(
        'sales_today',coalesce((select amount from daily_sales,bounds where date=today),0),
        'sales_yesterday',coalesce((select amount from daily_sales,bounds where date=today-1),0),
        'payments_count_today',(select count(*) from sales,bounds where date=today),
        'customers_paid_today',(select count(distinct customer_id) from sales,bounds where date=today),
        'expense_today_approved',coalesce((select amount from daily_expenses,bounds where day=today),0),
        'expense_week_approved_total',coalesce((select sum(amount) from expenses,bounds where day>=week and day<week+7),0),
        'sales_mtd',coalesce((select sum(amount) from sales,bounds where date between month and today),0),
        'expenses_mtd',coalesce((select sum(amount) from expenses,bounds where day>=month and day<(month+interval '1 month')::date),0)),
    'leads', jsonb_build_object(
        'today',(select count(*) from "Axelera-Trading-Plus".customers,bounds where (coalesce(lead_registered_at,date_registered) at time zone 'Africa/Accra')::date=today),
        'week',(select count(*) from "Axelera-Trading-Plus".customers,bounds where (coalesce(lead_registered_at,date_registered) at time zone 'Africa/Accra')::date>=week and (coalesce(lead_registered_at,date_registered) at time zone 'Africa/Accra')::date<week+7),
        'month',(select count(*) from "Axelera-Trading-Plus".customers,bounds where (coalesce(lead_registered_at,date_registered) at time zone 'Africa/Accra')::date>=month and (coalesce(lead_registered_at,date_registered) at time zone 'Africa/Accra')::date<(month+interval '1 month')::date)),
    'conversions', jsonb_build_object(
        'today',(select count(*) from "Axelera-Trading-Plus".customers,bounds where (lead_converted_at at time zone 'Africa/Accra')::date=today),
        'week',(select count(*) from "Axelera-Trading-Plus".customers,bounds where (lead_converted_at at time zone 'Africa/Accra')::date>=week and (lead_converted_at at time zone 'Africa/Accra')::date<week+7),
        'month',(select count(*) from "Axelera-Trading-Plus".customers,bounds where (lead_converted_at at time zone 'Africa/Accra')::date>=month and (lead_converted_at at time zone 'Africa/Accra')::date<(month+interval '1 month')::date)),
    'charts', jsonb_build_object(
        'hourly',jsonb_build_object(
            'labels',(select jsonb_agg(lpad(h::text,2,'0')||':00' order by h) from generate_series(0,23) h),
            'today',(select jsonb_agg(coalesce((select sum(s.amount) from sales s where (s.created_at at time zone 'Africa/Accra')::date=p_today and extract(hour from s.created_at at time zone 'Africa/Accra')=h),0) order by h) from generate_series(0,23) h),
            'yesterday',(select jsonb_agg(coalesce((select sum(s.amount) from sales s where (s.created_at at time zone 'Africa/Accra')::date=p_today-1 and extract(hour from s.created_at at time zone 'Africa/Accra')=h),0) order by h) from generate_series(0,23) h)),
        'sales_month',jsonb_build_object('labels',(select jsonb_agg(day order by day) from month_days),'values',(select jsonb_agg(coalesce(s.amount,0) order by d.day) from month_days d left join daily_sales s on s.date=d.day)),
        'expense_month',jsonb_build_object('labels',(select jsonb_agg(day order by day) from month_days),'values',(select jsonb_agg(coalesce(e.amount,0) order by d.day) from month_days d left join daily_expenses e on e.day=d.day))),
    'leaderboards', jsonb_build_object('managers',coalesce((select jsonb_agg(to_jsonb(m)) from managers m),'[]'::jsonb),'agents',coalesce((select jsonb_agg(to_jsonb(a)) from agents a),'[]'::jsonb)),
    'expense_week_categories',coalesce((select jsonb_agg(to_jsonb(c)) from categories c),'[]'::jsonb),
    'products',jsonb_build_object(
        'summary',jsonb_build_object('new_products_sold_count',coalesce((select sum(quantity) from selected_purchases),0),'purchases_count',(select count(*) from selected_purchases),'unique_customers',(select count(distinct customer_id) from selected_purchases),'revenue_total',coalesce((select sum(total_price) from selected_purchases),0)),
        'top_products',coalesce((select jsonb_agg(to_jsonb(p)) from top_products p),'[]'::jsonb),
        'recent_products',coalesce((select jsonb_agg(to_jsonb(p)) from recent_products p),'[]'::jsonb))
);
$$;
revoke all on function public.executive_dashboard_snapshot(date,text) from public,anon,authenticated;
grant execute on function public.executive_dashboard_snapshot(date,text) to service_role;

create function public.executive_closed_cards_summary(p_today date, p_start date, p_end date)
returns jsonb language sql stable security invoker set search_path = '' as $$
with closures as (
    select *, (closed_at at time zone 'Africa/Accra')::date as day
    from "Axelera-Trading-Plus".card_closures
), selected as (
    select * from closures where day between p_start and p_end
), agents as (
    select c.by_user as agent_id,coalesce(u.name,'Unknown Agent') as name,u.image_url,count(*) as count
    from selected c left join "Axelera-Trading-Plus".users u on u._id=c.by_user
    group by c.by_user,u.name,u.image_url order by count desc,c.by_user limit 5
)
select jsonb_build_object(
    'ok',true,
    'counts',jsonb_build_object('total_closed',(select count(*) from selected),
        'closed_today',(select count(*) from closures where day=p_today),
        'closed_week',(select count(*) from closures where day>=date_trunc('week',p_today)::date and day<date_trunc('week',p_today)::date+7),
        'closed_month',(select count(*) from closures where day>=date_trunc('month',p_today)::date and day<(date_trunc('month',p_today)+interval '1 month')::date)),
    'totals',jsonb_build_object('total_kept',coalesce((select sum(kept_amount) from selected),0),'total_forfeited',coalesce((select sum(forfeited_amount) from selected),0)),
    'top_agents',coalesce((select jsonb_agg(to_jsonb(a)) from agents a),'[]'::jsonb),
    'missing_images_count',(select count(*) from selected where nullif(trim(image_url),'') is null)
);
$$;
revoke all on function public.executive_closed_cards_summary(date,date,date) from public,anon,authenticated;
grant execute on function public.executive_closed_cards_summary(date,date,date) to service_role;
notify pgrst, 'reload schema';
