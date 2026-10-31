create table "Axelera-Trading-Plus".payroll_batches (
 id uuid primary key default gen_random_uuid(),manager_id text not null references "Axelera-Trading-Plus".users(_id),
 month date not null check(extract(day from month)=1),status text not null default 'Draft',
 submitted_at timestamptz,reviewed_at timestamptz,reviewed_by text references "Axelera-Trading-Plus".users(_id),
 hr_comment text not null default '',updated_at timestamptz not null default now(),unique(manager_id,month)
);
create table "Axelera-Trading-Plus".payroll_batch_items (
 batch_id uuid not null references "Axelera-Trading-Plus".payroll_batches(id),
 agent_id text not null references "Axelera-Trading-Plus".users(_id),
 base_salary numeric(18,2) not null default 0,commission numeric(18,2) not null default 0,
 bonus numeric(18,2) not null default 0,allowance numeric(18,2) not null default 0,other_pay numeric(18,2) not null default 0,
 tips_amount numeric(18,2) not null default 0,deduction_amount numeric(18,2) not null default 0,
 deduction_reason text not null default '',manager_note text not null default '',hr_note text not null default '',
 status text not null default 'Draft',approved_at timestamptz,primary key(batch_id,agent_id),
 check(least(base_salary,commission,bonus,allowance,other_pay,tips_amount,deduction_amount)>=0),
 check(greatest(base_salary,commission,bonus,allowance,other_pay,tips_amount,deduction_amount)<'Infinity'::numeric)
);
create index payroll_items_agent_idx on "Axelera-Trading-Plus".payroll_batch_items(agent_id,batch_id);
do $$ declare t text; begin
 foreach t in array array['payroll_batches','payroll_batch_items'] loop
  execute format('alter table %I.%I enable row level security','Axelera-Trading-Plus',t);
  execute format('revoke all on %I.%I from public,anon,authenticated','Axelera-Trading-Plus',t);
  execute format('grant select,insert,update,delete on %I.%I to service_role','Axelera-Trading-Plus',t);
 end loop;
end $$;
create function public.agent_payroll_management(p_actor text,p_operation text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; batch "Axelera-Trading-Plus".payroll_batches;
 prior "Axelera-Trading-Plus".workflow_requests; row jsonb; employee "Axelera-Trading-Plus".users;
 result jsonb; new_status text; v_month date;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('manager','hr','admin','executive') then raise exception using errcode='42501',message='Payroll management required'; end if;
 if p_request_key is null or length(p_request_key) not between 8 and 200 then raise exception 'Request key required'; end if;
 perform pg_advisory_xact_lock(hashtextextended('payroll-request:'||p_actor||':'||p_request_key,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
  if prior.operation<>'payroll:'||p_operation or prior.payload<>p_data then raise exception using errcode='23505',message='Request key reused'; end if;
  return prior.result;
 end if;
 if p_operation in ('save','submit') then
  if u.role<>'manager' then raise exception using errcode='42501',message='Manager required'; end if;
  v_month:=(p_data->>'month')::date;
  perform pg_advisory_xact_lock(hashtextextended('payroll-month:'||p_actor||':'||v_month,0));
  if p_operation='save' then insert into "Axelera-Trading-Plus".payroll_batches(manager_id,month) values(p_actor,v_month) on conflict do nothing;end if;
  select * into batch from "Axelera-Trading-Plus".payroll_batches where manager_id=p_actor and month=v_month for update;
  if not found then raise exception 'Save payroll before submitting';end if;
  if batch.status not in ('Draft','Rejected','Sent Back') then raise exception 'Payroll is locked';end if;
  if p_operation='save' then
   if jsonb_typeof(p_data->'items') is distinct from 'array' or jsonb_array_length(p_data->'items')=0 then raise exception 'Payroll items required';end if;
   for row in select value from jsonb_array_elements(p_data->'items') loop
    select * into employee from "Axelera-Trading-Plus".users where _id=row->>'agent_id' and role='agent' and manager_id=p_actor and is_active;
    if not found then raise exception using errcode='42501',message='Agent outside your team';end if;
    insert into "Axelera-Trading-Plus".payroll_batch_items(batch_id,agent_id,base_salary,commission,bonus,allowance,other_pay,manager_note)
     values(batch.id,employee._id,coalesce((row->>'base_salary')::numeric,0),coalesce((row->>'commission')::numeric,0),coalesce((row->>'bonus')::numeric,0),coalesce((row->>'allowance')::numeric,0),coalesce((row->>'other_pay')::numeric,0),coalesce(row->>'manager_note',''))
     on conflict(batch_id,agent_id) do update set base_salary=excluded.base_salary,commission=excluded.commission,bonus=excluded.bonus,allowance=excluded.allowance,other_pay=excluded.other_pay,manager_note=excluded.manager_note;
   end loop;
  else
   if not exists(select 1 from "Axelera-Trading-Plus".payroll_batch_items where batch_id=batch.id and base_salary+commission+bonus+allowance+other_pay>0) then raise exception 'Enter at least one payroll amount';end if;
   update "Axelera-Trading-Plus".payroll_batch_items set status='Pending HR Review',approved_at=null where batch_id=batch.id;
   update "Axelera-Trading-Plus".payroll_batches set status='Pending HR Review',submitted_at=now() where id=batch.id;
  end if;
 else
  if u.role not in ('hr','admin','executive') then raise exception using errcode='42501',message='HR reviewer required';end if;
  select * into batch from "Axelera-Trading-Plus".payroll_batches where id=(p_data->>'payroll_id')::uuid for update;
  if not found then raise exception 'Payroll not found';end if;
  if batch.status not in ('Pending HR Review','Submitted','Under Review') then raise exception 'Payroll is not awaiting review';end if;
  if p_operation='review_save' then
   for row in select value from jsonb_array_elements(p_data->'items') loop
    update "Axelera-Trading-Plus".payroll_batch_items set tips_amount=coalesce((row->>'tips_amount')::numeric,0),deduction_amount=coalesce((row->>'deduction_amount')::numeric,0),
     deduction_reason=coalesce(row->>'deduction_reason',''),hr_note=coalesce(row->>'hr_note','') where batch_id=batch.id and agent_id=row->>'agent_id' and status<>'Approved';
   end loop;
   update "Axelera-Trading-Plus".payroll_batches set status='Under Review' where id=batch.id;
  elsif p_operation in ('review_item','review_batch') then
   new_status:=case p_data->>'action' when 'approve' then 'Approved' when 'approve_all' then 'Approved' when 'reject' then 'Rejected' when 'send_back' then 'Sent Back' else null end;
   if new_status is null then raise exception 'Invalid payroll decision';end if;
   if p_operation='review_item' and not exists(select 1 from "Axelera-Trading-Plus".payroll_batch_items where batch_id=batch.id and agent_id=p_data->>'agent_id') then raise exception 'Payroll item not found';end if;
   if exists(select 1 from "Axelera-Trading-Plus".payroll_batch_items where batch_id=batch.id and agent_id=p_actor and (p_operation='review_batch' or agent_id=p_data->>'agent_id')) then raise exception using errcode='42501',message='Cannot approve your own payroll';end if;
   update "Axelera-Trading-Plus".payroll_batch_items set status=new_status,approved_at=case when new_status='Approved' then now() else null end,hr_note=coalesce(nullif(p_data->>'comment',''),nullif(p_data->>'hr_note',''),hr_note)
    where batch_id=batch.id and (p_operation='review_batch' or agent_id=p_data->>'agent_id');
   update "Axelera-Trading-Plus".payroll_batches set status=case
    when not exists(select 1 from "Axelera-Trading-Plus".payroll_batch_items where batch_id=batch.id and status<>'Approved') then 'Approved'
    when p_operation='review_batch' then new_status else 'Under Review' end,
    reviewed_by=p_actor,reviewed_at=now(),hr_comment=coalesce(p_data->>'comment',hr_comment) where id=batch.id;
  else raise exception 'Unsupported payroll operation';end if;
 end if;
 update "Axelera-Trading-Plus".employee_payroll_entries e set status=case when i.status='Rejected' then 'Rejected' when i.status in ('Pending HR Review','Submitted') then 'Submitted' else 'Draft' end,updated_at=now()
 from "Axelera-Trading-Plus".payroll_batch_items i where i.batch_id=batch.id and i.agent_id=e.employee_id and e.payroll_month=batch.month and i.status<>'Approved';
 -- Publish only approved employee rows, atomically with HR's decision.
 insert into "Axelera-Trading-Plus".employee_payroll_entries(employee_id,payroll_month,status,base_salary,commission,bonus,allowance,other_pay,gross_pay,deduction_amount,net_pay,deduction_reason,manager_note,hr_note,approved_at)
  select agent_id,batch.month,'Approved',base_salary,commission,bonus,allowance,other_pay+tips_amount,
   base_salary+commission+bonus+allowance+other_pay+tips_amount,deduction_amount,
   greatest(0,base_salary+commission+bonus+allowance+other_pay+tips_amount-deduction_amount),deduction_reason,manager_note,hr_note,approved_at
  from "Axelera-Trading-Plus".payroll_batch_items where batch_id=batch.id and status='Approved'
  on conflict(employee_id,payroll_month) do update set status=excluded.status,base_salary=excluded.base_salary,commission=excluded.commission,bonus=excluded.bonus,
   allowance=excluded.allowance,other_pay=excluded.other_pay,gross_pay=excluded.gross_pay,deduction_amount=excluded.deduction_amount,net_pay=excluded.net_pay,
   deduction_reason=excluded.deduction_reason,manager_note=excluded.manager_note,hr_note=excluded.hr_note,approved_at=excluded.approved_at,updated_at=now();
 update "Axelera-Trading-Plus".payroll_batches set updated_at=now() where id=batch.id returning status into new_status;
 result:=jsonb_build_object('ok',true,'payroll_id',batch.id,'status',new_status,'message','Payroll saved.');
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,'payroll:'||p_operation,p_data,result,now());
 return result;
end; $$;

create function public.agent_payroll_batches(p_actor text,p_month date default null,p_id uuid default null)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('manager','hr','admin','executive') then raise exception using errcode='42501',message='Payroll management required';end if;
 with batches as materialized (
  select b.*,m.name manager_name,m.branch branch_name from "Axelera-Trading-Plus".payroll_batches b join "Axelera-Trading-Plus".users m on m._id=b.manager_id
  where (u.role<>'manager' or b.manager_id=p_actor) and (p_month is null or b.month=p_month) and (p_id is null or b.id=p_id)
 ) select jsonb_build_object('batches',coalesce((select jsonb_agg(to_jsonb(b)||jsonb_build_object('items',
  coalesce((select jsonb_agg(to_jsonb(i)||jsonb_build_object('agent_name',person.name,'branch_name',person.branch,'gross_pay',i.base_salary+i.commission+i.bonus+i.allowance+i.other_pay+i.tips_amount,
  'net_pay',greatest(0,i.base_salary+i.commission+i.bonus+i.allowance+i.other_pay+i.tips_amount-i.deduction_amount)) order by person.name,person._id)
  from "Axelera-Trading-Plus".payroll_batch_items i join "Axelera-Trading-Plus".users person on person._id=i.agent_id where i.batch_id=b.id),'[]'::jsonb)) order by b.month desc,b.id) from batches b),'[]'::jsonb),
  'agents',coalesce((select jsonb_agg(jsonb_build_object('_id',_id,'name',name,'branch',branch) order by name,_id) from "Axelera-Trading-Plus".users where role='agent' and is_active and (u.role<>'manager' or manager_id=p_actor)),'[]'::jsonb)) into result;
 return result;
end; $$;
revoke all on function public.agent_payroll_management(text,text,text,jsonb),public.agent_payroll_batches(text,date,uuid) from public,anon,authenticated;
grant execute on function public.agent_payroll_management(text,text,text,jsonb),public.agent_payroll_batches(text,date,uuid) to service_role;
notify pgrst,'reload schema';
