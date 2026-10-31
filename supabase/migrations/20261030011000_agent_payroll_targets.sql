-- Published employee payroll rows are separate from internal HR approval drafts.
create table "Axelera-Trading-Plus".employee_payroll_entries (
 _id uuid primary key default gen_random_uuid(),
 employee_id text not null references "Axelera-Trading-Plus".users(_id),
 payroll_month date not null check(extract(day from payroll_month)=1),
 status text not null check(status in ('Draft','Submitted','Approved','Paid','Rejected')),
 base_salary numeric(18,2) not null default 0 check(base_salary>=0),
 commission numeric(18,2) not null default 0 check(commission>=0),
 bonus numeric(18,2) not null default 0 check(bonus>=0),
 allowance numeric(18,2) not null default 0 check(allowance>=0),
 other_pay numeric(18,2) not null default 0 check(other_pay>=0),
 gross_pay numeric(18,2) not null check(gross_pay>=0),
 deduction_amount numeric(18,2) not null default 0 check(deduction_amount>=0),
 net_pay numeric(18,2) not null check(net_pay>=0),
 deduction_reason text not null default '',
 manager_note text not null default '',hr_note text not null default '',
 manager_amount numeric(18,2), hr_amount numeric(18,2),
 deductions jsonb not null default '[]'::jsonb check(jsonb_typeof(deductions)='array'),
 adjustments jsonb not null default '[]'::jsonb check(jsonb_typeof(adjustments)='array'),
 global_deductions jsonb not null default '[]'::jsonb check(jsonb_typeof(global_deductions)='array'),
 approved_at timestamptz,updated_at timestamptz not null default now(),
 unique(employee_id,payroll_month)
);
create index employee_payroll_approved_idx on "Axelera-Trading-Plus".employee_payroll_entries(employee_id,payroll_month desc) where status in ('Approved','Paid');
create table "Axelera-Trading-Plus".employee_payroll_deductions (
 _id uuid primary key default gen_random_uuid(),employee_id text not null references "Axelera-Trading-Plus".users(_id),
 month date not null check(extract(day from month)=1),date date not null,
 amount numeric(18,2) not null check(amount>=0),reason text not null,
 created_at timestamptz not null default now()
);
create index employee_payroll_deductions_owner_idx on "Axelera-Trading-Plus".employee_payroll_deductions(employee_id,month,created_at desc);
create table "Axelera-Trading-Plus".employee_wages_tips (
 _id uuid primary key default gen_random_uuid(),employee_id text not null references "Axelera-Trading-Plus".users(_id),
 date date not null,amount numeric(18,2) not null check(amount>=0),reason text not null,
 created_at timestamptz not null default now()
);
create index employee_wages_owner_idx on "Axelera-Trading-Plus".employee_wages_tips(employee_id,date desc);
create table "Axelera-Trading-Plus".agent_targets (
 _id uuid primary key default gen_random_uuid(),agent_id text not null references "Axelera-Trading-Plus".users(_id),
 period text not null check(period in ('daily','weekly','monthly','custom')),
 start_date date not null,end_date date not null check(end_date>=start_date),
 product_quota integer not null default 0 check(product_quota>=0),
 cash_quota numeric(18,2) not null default 0 check(cash_quota>=0),
 customer_quota integer not null default 0 check(customer_quota>=0),
 created_by text not null references "Axelera-Trading-Plus".users(_id),
 created_at timestamptz not null default now(),unique(agent_id,period,start_date,end_date)
);
create index agent_targets_owner_idx on "Axelera-Trading-Plus".agent_targets(agent_id,start_date,end_date);
do $$ declare t text; begin
 foreach t in array array['employee_payroll_entries','employee_payroll_deductions','employee_wages_tips','agent_targets'] loop
   execute format('alter table %I.%I enable row level security','Axelera-Trading-Plus',t);
   execute format('revoke all on %I.%I from public,anon,authenticated','Axelera-Trading-Plus',t);
   execute format('grant select,insert,update,delete on %I.%I to service_role','Axelera-Trading-Plus',t);
   execute format('create view public.%I with(security_invoker=true) as select * from %I.%I',t,'Axelera-Trading-Plus',t);
   execute format('revoke all on public.%I from public,anon,authenticated',t);
   execute format('grant select,insert,update,delete on public.%I to service_role',t);
 end loop;
end $$;
create function public.agent_target_progress(p_actor text)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role<>'agent' then raise exception using errcode='42501',message='Agent required'; end if;
 select coalesce(jsonb_agg(to_jsonb(t) order by start_date,period),'[]'::jsonb) into result from (
   select t.*,
    (select count(*) from "Axelera-Trading-Plus".customer_purchases p join "Axelera-Trading-Plus".customers c on c._id=p.customer_id where c.agent_id=p_actor and p.purchase_date between t.start_date and t.end_date and p.status<>'closed') product_achieved,
    coalesce((select sum(p.amount) from "Axelera-Trading-Plus".payments p where p.agent_id=p_actor and p.voided_at is null and p.payment_type is distinct from 'WITHDRAWAL' and p.date between t.start_date and t.end_date),0) cash_achieved,
    (select count(*) from "Axelera-Trading-Plus".customers c where c.agent_id=p_actor and not c.archived and c.date_registered>=t.start_date and c.date_registered<t.end_date+1) customer_achieved
   from "Axelera-Trading-Plus".agent_targets t where t.agent_id=p_actor and (now() at time zone 'Africa/Accra')::date between start_date and end_date
 ) t;
 return result;
end; $$;
revoke all on function public.agent_target_progress(text) from public,anon,authenticated;
grant execute on function public.agent_target_progress(text) to service_role;
notify pgrst,'reload schema';
