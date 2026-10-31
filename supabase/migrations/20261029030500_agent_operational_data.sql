create table "Axelera-Trading-Plus".agent_tasks (
    _id text primary key default substr(replace(gen_random_uuid()::text,'-',''),1,24),
    agent_id text not null references "Axelera-Trading-Plus".users(_id),
    title text not null, message text not null default '', status text not null default 'pending',
    created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create index agent_tasks_owner_idx on "Axelera-Trading-Plus".agent_tasks(agent_id,status,created_at desc);
create table "Axelera-Trading-Plus".agent_todos (
    _id text primary key default substr(replace(gen_random_uuid()::text,'-',''),1,24),
    agent_id text not null references "Axelera-Trading-Plus".users(_id),
    title text not null, completed boolean not null default false,
    created_at timestamptz not null default now()
);
create index agent_todos_owner_idx on "Axelera-Trading-Plus".agent_todos(agent_id,created_at desc);
create table "Axelera-Trading-Plus".agent_complaints (
    _id text primary key default substr(replace(gen_random_uuid()::text,'-',''),1,24),
    agent_id text not null references "Axelera-Trading-Plus".users(_id),
    customer_id text references "Axelera-Trading-Plus".customers(_id),
    title text not null, description text not null default '',
    status text not null default 'Open', replies jsonb not null default '[]'::jsonb,
    created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create index agent_complaints_owner_idx on "Axelera-Trading-Plus".agent_complaints(agent_id,status,created_at desc);
create index agent_complaints_customer_idx on "Axelera-Trading-Plus".agent_complaints(customer_id);
create table "Axelera-Trading-Plus".agent_commissions (
    _id text primary key default substr(replace(gen_random_uuid()::text,'-',''),1,24),
    agent_id text not null references "Axelera-Trading-Plus".users(_id),
    purchase_id text not null unique references "Axelera-Trading-Plus".customer_purchases(_id),
    commission_amount numeric(18,2) not null check(commission_amount>=0),
    status text not null default 'pending', created_at timestamptz not null default now()
);
create index agent_commissions_owner_idx on "Axelera-Trading-Plus".agent_commissions(agent_id,status);
create table "Axelera-Trading-Plus".uploaded_images (
    id uuid primary key default gen_random_uuid(),
    actor_id text not null, provider text not null, provider_id text, url text not null,
    created_at timestamptz not null default now()
);
do $$ declare t text; begin
foreach t in array array['agent_tasks','agent_todos','agent_complaints','agent_commissions','uploaded_images'] loop
 execute format('alter table %I.%I enable row level security','Axelera-Trading-Plus',t);
 execute format('revoke all on %I.%I from public,anon,authenticated','Axelera-Trading-Plus',t);
 execute format('grant select,insert,update,delete on %I.%I to service_role','Axelera-Trading-Plus',t);
 execute format('create view public.%I with(security_invoker=true) as select * from %I.%I',t,'Axelera-Trading-Plus',t);
 execute format('revoke all on public.%I from public,anon,authenticated',t);
 execute format('grant select,insert,update,delete on public.%I to service_role',t);
end loop;
end $$;

create function public.agent_account_summary(p_actor text,p_start date default null,p_end date default null)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role<>'agent' then raise exception using errcode='42501',message='Agent required'; end if;
 select jsonb_build_object(
   'range_total',coalesce((select sum(amount) from "Axelera-Trading-Plus".agent_cash_ledger where agent_id=p_actor and (p_start is null or date>=p_start) and (p_end is null or date<=p_end)),0),
   'range_count',(select count(*) from "Axelera-Trading-Plus".agent_cash_ledger where agent_id=p_actor and (p_start is null or date>=p_start) and (p_end is null or date<=p_end)),
   'today_total',coalesce((select sum(amount) from "Axelera-Trading-Plus".agent_cash_ledger where agent_id=p_actor and date=(now() at time zone 'Africa/Accra')::date),0),
   'today_count',(select count(*) from "Axelera-Trading-Plus".agent_cash_ledger where agent_id=p_actor and date=(now() at time zone 'Africa/Accra')::date),
   'pending_tasks',(select count(*) from "Axelera-Trading-Plus".agent_tasks where agent_id=p_actor and status not in ('completed','read')),
   'complaints_count',(select count(*) from "Axelera-Trading-Plus".agent_complaints where agent_id=p_actor and status not in ('Resolved','Closed')),
   'deliveries_count',(select count(*) from "Axelera-Trading-Plus".packages where agent_id=p_actor and status<>'delivered'),
   'commission_total',coalesce((select sum(commission_amount) from "Axelera-Trading-Plus".agent_commissions where agent_id=p_actor and status='approved'),0)
 ) into result;
 return result;
end; $$;
revoke all on function public.agent_account_summary(text,date,date) from public,anon,authenticated;
grant execute on function public.agent_account_summary(text,date,date) to service_role;
notify pgrst,'reload schema';
