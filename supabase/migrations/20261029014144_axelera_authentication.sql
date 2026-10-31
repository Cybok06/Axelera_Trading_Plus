-- Application namespace; the Supabase-managed database remains named postgres.
create schema "Axelera-Trading-Plus";
comment on schema "Axelera-Trading-Plus" is 'AXELERA TRADING PLUS application data';

create table "Axelera-Trading-Plus".users (
    _id text primary key,
    username text not null check (length(trim(username)) > 0),
    password text not null check (password ~ '^\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}$'),
    role text not null,
    name text not null,
    phone text,
    email text,
    gender text,
    branch text,
    position text,
    location text,
    start_date date,
    image_url text,
    status text not null default 'Active',
    assets jsonb not null default '[]'::jsonb check (jsonb_typeof(assets) = 'array'),
    date_registered timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    created_at timestamptz not null default now(),
    custom_fields jsonb not null default '[]'::jsonb check (jsonb_typeof(custom_fields) = 'array'),
    date_employed date,
    employee_id text,
    employment_status text,
    other_income text,
    account_group_id text not null,
    primary_role text,
    primary_user_id text references "Axelera-Trading-Plus".users (_id) deferrable initially deferred,
    manager_id text,
    main_admin boolean not null default false,
    is_active boolean not null default true,
    account_locked boolean not null default false,
    login_blocked boolean not null default false,
    auth_version text not null default '0',
    unique (username, role)
);
create index users_account_group_idx on "Axelera-Trading-Plus".users (account_group_id, date_registered);
create index users_primary_user_idx on "Axelera-Trading-Plus".users (primary_user_id);
create index users_manager_idx on "Axelera-Trading-Plus".users (manager_id);

create table "Axelera-Trading-Plus".login_logs (
    id uuid primary key default gen_random_uuid(),
    user_id text not null references "Axelera-Trading-Plus".users (_id),
    username text,
    role text,
    timestamp timestamptz not null default now(),
    details jsonb not null default '{}'::jsonb
);
create index login_logs_user_timestamp_idx on "Axelera-Trading-Plus".login_logs (user_id, timestamp desc);

alter table "Axelera-Trading-Plus".users enable row level security;
alter table "Axelera-Trading-Plus".login_logs enable row level security;
revoke all on schema "Axelera-Trading-Plus" from public, anon, authenticated;
revoke all on all tables in schema "Axelera-Trading-Plus" from public, anon, authenticated;
grant usage on schema "Axelera-Trading-Plus" to service_role;
grant select, insert, update, delete on "Axelera-Trading-Plus".users to service_role;
grant select, insert on "Axelera-Trading-Plus".login_logs to service_role;

-- Simple, updatable API views avoid changing the project's exposed schema list.
-- security_invoker preserves the permissions and RLS of the underlying tables.
create view public.users with (security_invoker = true) as
    select * from "Axelera-Trading-Plus".users;
create view public.login_logs with (security_invoker = true) as
    select * from "Axelera-Trading-Plus".login_logs;
revoke all on public.users, public.login_logs from public, anon, authenticated;
grant select, insert, update, delete on public.users to service_role;
grant select, insert on public.login_logs to service_role;
notify pgrst, 'reload schema';
