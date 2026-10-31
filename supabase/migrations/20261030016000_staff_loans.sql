create table "Axelera-Trading-Plus".staff_loan_manual_staff (
 _id uuid primary key default gen_random_uuid(),staff_code text not null unique,
 name text not null,phone text not null,branch text not null default '',role text not null default 'Manual staff'
);
create table "Axelera-Trading-Plus".staff_loans (
 _id uuid primary key default gen_random_uuid(),employee_id text references "Axelera-Trading-Plus".users(_id),
 manual_staff_id uuid references "Axelera-Trading-Plus".staff_loan_manual_staff(_id),
 employee jsonb not null,kind text not null check(kind in ('Loan','Advance','Shared expense')),reason text not null,
 issued_date date not null,due_date date not null check(due_date>=issued_date),
 total_cents bigint not null check(total_cents>0),company_cents bigint not null check(company_cents>=0 and company_cents<=total_cents),
 principal_cents bigint generated always as(total_cents-company_cents) stored,
 created_by text not null references "Axelera-Trading-Plus".users(_id),created_at timestamptz not null default now(),
 check(num_nonnulls(employee_id,manual_staff_id)=1)
);
create index staff_loans_employee_idx on "Axelera-Trading-Plus".staff_loans(employee_id,created_at desc);
create index staff_loans_manual_idx on "Axelera-Trading-Plus".staff_loans(manual_staff_id);
create table "Axelera-Trading-Plus".staff_loan_payments (
 _id uuid primary key default gen_random_uuid(),loan_id uuid not null references "Axelera-Trading-Plus".staff_loans(_id),
 amount_cents bigint not null check(amount_cents>0),date date not null,
 method text not null check(method in ('Repayment','Payroll deduction')),reference text not null,notes text not null default '',
 recorded_by text not null references "Axelera-Trading-Plus".users(_id),created_at timestamptz not null default now()
);
create index loan_payments_loan_idx on "Axelera-Trading-Plus".staff_loan_payments(loan_id,created_at);
do $$ declare t text; begin
 foreach t in array array['staff_loan_manual_staff','staff_loans','staff_loan_payments'] loop
  execute format('alter table %I.%I enable row level security','Axelera-Trading-Plus',t);
  execute format('revoke all on %I.%I from public,anon,authenticated','Axelera-Trading-Plus',t);
  execute format('grant select,insert on %I.%I to service_role','Axelera-Trading-Plus',t);
 end loop;
end $$;
create function public.staff_loan_mutation(p_actor text,p_operation text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; employee "Axelera-Trading-Plus".users;
 manual_person "Axelera-Trading-Plus".staff_loan_manual_staff; prior "Axelera-Trading-Plus".workflow_requests;
 loan "Axelera-Trading-Plus".staff_loans; result jsonb; v_loan_id uuid; amount bigint; paid bigint;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('hr','admin','executive','manager') then raise exception using errcode='42501',message='Loan management required'; end if;
 if p_request_key is null or length(p_request_key) not between 8 and 200 then raise exception 'Request key required'; end if;
 perform pg_advisory_xact_lock(hashtextextended('loan-request:'||p_actor||':'||p_request_key,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
  if prior.operation<>'loan:'||p_operation or prior.payload<>p_data then raise exception using errcode='23505',message='Request key reused'; end if;
  return prior.result;
 end if;
 if p_operation='create' then
  if (p_data->>'manual')::boolean is true then
   if nullif(p_data->>'employee_id','') is not null then
    select * into manual_person from "Axelera-Trading-Plus".staff_loan_manual_staff where _id=(p_data->>'employee_id')::uuid;
   else
    if length(trim(coalesce(p_data#>>'{staff,name}','')))=0 or length(trim(coalesce(p_data#>>'{staff,phone}','')))=0 or length(trim(coalesce(p_data#>>'{staff,staff_code}','')))=0 then raise exception 'Manual staff details required'; end if;
    insert into "Axelera-Trading-Plus".staff_loan_manual_staff(name,phone,staff_code,branch)
     values(trim(p_data#>>'{staff,name}'),trim(p_data#>>'{staff,phone}'),trim(p_data#>>'{staff,staff_code}'),coalesce(p_data#>>'{staff,branch}','')) on conflict(staff_code) do nothing;
    select * into manual_person from "Axelera-Trading-Plus".staff_loan_manual_staff where staff_code=trim(p_data#>>'{staff,staff_code}');
    if manual_person.name<>trim(p_data#>>'{staff,name}') or manual_person.phone<>trim(p_data#>>'{staff,phone}') then raise exception 'Staff reference belongs to a different identity'; end if;
   end if;
   if manual_person._id is null then raise exception 'Manual staff not found'; end if;
   if u.role='manager' and manual_person.branch is distinct from u.branch then raise exception using errcode='42501',message='Outside your branch'; end if;
  else
   select * into employee from "Axelera-Trading-Plus".users where _id=p_data->>'employee_id';
   if not found then raise exception 'Employee not found'; end if;
   if u.role='manager' and employee.branch is distinct from u.branch then raise exception using errcode='42501',message='Outside your branch'; end if;
  end if;
  if (p_data->>'issued_date')::date>current_date then raise exception 'Issue date cannot be in the future'; end if;
  insert into "Axelera-Trading-Plus".staff_loans(employee_id,manual_staff_id,employee,kind,reason,issued_date,due_date,total_cents,company_cents,created_by)
   values(employee._id,manual_person._id,case when manual_person._id is not null then to_jsonb(manual_person) else jsonb_build_object('name',employee.name,'role',employee.role,'phone',employee.phone,'branch',employee.branch,'staff_code',employee.employee_id) end,
    p_data->>'kind',p_data->>'reason',(p_data->>'issued_date')::date,(p_data->>'due_date')::date,(p_data->>'total_cents')::bigint,(p_data->>'company_cents')::bigint,p_actor)
   returning _id into v_loan_id;
 elsif p_operation='payment' then
  v_loan_id:=(p_data->>'loan_id')::uuid;
  select * into loan from "Axelera-Trading-Plus".staff_loans where _id=v_loan_id for update;
  if not found then raise exception 'Loan not found'; end if;
  if u.role='manager' and loan.employee->>'branch' is distinct from u.branch then raise exception using errcode='42501',message='Outside your branch'; end if;
  amount:=(p_data->>'amount_cents')::bigint;
  select coalesce(sum(amount_cents),0) into paid from "Axelera-Trading-Plus".staff_loan_payments where staff_loan_payments.loan_id=v_loan_id;
  if amount<=0 or amount>loan.principal_cents-paid then raise exception 'Payment exceeds the remaining balance'; end if;
  if (p_data->>'date')::date<loan.issued_date or (p_data->>'date')::date>current_date then raise exception 'Invalid payment date'; end if;
  insert into "Axelera-Trading-Plus".staff_loan_payments(loan_id,amount_cents,date,method,reference,notes,recorded_by)
   values(v_loan_id,amount,(p_data->>'date')::date,p_data->>'method',p_data->>'reference',coalesce(p_data->>'notes',''),p_actor);
 else raise exception 'Unsupported loan operation'; end if;
 result:=jsonb_build_object('ok',true,'loan_id',v_loan_id);
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,'loan:'||p_operation,p_data,result,now());
 return result;
end; $$;

create function public.staff_loan_workspace(p_actor text,p_own boolean default true,p_employee text default null,p_manual boolean default false)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('agent','manager','hr','admin','executive') then raise exception using errcode='42501',message='Access denied'; end if;
 with visible as materialized (
  select l.*,coalesce(sum(p.amount_cents),0) paid_cents from "Axelera-Trading-Plus".staff_loans l
  left join "Axelera-Trading-Plus".staff_loan_payments p on p.loan_id=l._id
  where ((u.role='agent' or p_own) and l.employee_id=p_actor or (not p_own and u.role in ('hr','admin','executive','manager') and (u.role<>'manager' or l.employee->>'branch'=u.branch)))
   and (p_employee is null or (case when p_manual then l.manual_staff_id::text else l.employee_id end)=p_employee)
  group by l._id
 ), rows as (
  select jsonb_build_object('id',l._id,'employee_id',coalesce(l.employee_id,l.manual_staff_id::text),'manual',l.manual_staff_id is not null,
   'employee',l.employee,'kind',l.kind,'reason',l.reason,'issued_date',l.issued_date,'due_date',l.due_date,
   'total',l.total_cents/100.0,'company',l.company_cents/100.0,'principal',l.principal_cents/100.0,
   'paid',l.paid_cents/100.0,'remaining',(l.principal_cents-l.paid_cents)/100.0,
   'status',case when l.principal_cents=l.paid_cents then 'Settled' when l.due_date<current_date then 'Overdue' else 'Open' end,
   'created_at',l.created_at,'created_by',jsonb_build_object('user_id',creator._id,'name',creator.name,'role',creator.role),
   'payments',coalesce((select jsonb_agg(jsonb_build_object('id',p._id,'date',p.date,'amount',p.amount_cents/100.0,'method',p.method,'reference',p.reference,'notes',p.notes,'recorded_by',jsonb_build_object('user_id',a._id,'name',a.name,'role',a.role)) order by p.created_at,p._id)
    from "Axelera-Trading-Plus".staff_loan_payments p join "Axelera-Trading-Plus".users a on a._id=p.recorded_by where p.loan_id=l._id),'[]'::jsonb)) doc,l.created_at
  from visible l join "Axelera-Trading-Plus".users creator on creator._id=l.created_by
 ) select jsonb_build_object('loans',coalesce((select jsonb_agg(doc order by created_at desc) from rows),'[]'::jsonb),
  'summary',jsonb_build_object('principal',coalesce((select sum(principal_cents)/100.0 from visible),0),
   'paid',coalesce((select sum(paid_cents)/100.0 from visible),0),'remaining',coalesce((select sum(principal_cents-paid_cents)/100.0 from visible),0),
   'overdue',coalesce((select sum(principal_cents-paid_cents)/100.0 from visible where due_date<current_date),0),
   'next_due',(select min(due_date) from visible where principal_cents>paid_cents)),
  'employees',case when u.role in ('hr','admin','executive','manager') then coalesce((select jsonb_agg(to_jsonb(p) order by name,id) from
   (select _id id,name,role,branch,false manual,employee_id staff_code from "Axelera-Trading-Plus".users where u.role<>'manager' or branch=u.branch
    union all select _id::text,name,role,branch,true,staff_code from "Axelera-Trading-Plus".staff_loan_manual_staff where u.role<>'manager' or branch=u.branch) p),'[]'::jsonb) else '[]'::jsonb end) into result;
 return result;
end; $$;
revoke all on function public.staff_loan_workspace(text,boolean,text,boolean),public.staff_loan_mutation(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.staff_loan_workspace(text,boolean,text,boolean),public.staff_loan_mutation(text,text,text,jsonb) to service_role;
notify pgrst,'reload schema';
