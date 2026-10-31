alter table "Axelera-Trading-Plus".agent_tasks add column created_by text references "Axelera-Trading-Plus".users(_id),
 add column customer_id text references "Axelera-Trading-Plus".customers(_id),add column image_url text,
 add column due_date date,add column priority text not null default 'Normal';
create or replace view public.agent_tasks with(security_invoker=true) as select * from "Axelera-Trading-Plus".agent_tasks;
create table "Axelera-Trading-Plus".customer_activities (
 id uuid primary key default gen_random_uuid(),customer_id text not null references "Axelera-Trading-Plus".customers(_id),
 actor_id text not null references "Axelera-Trading-Plus".users(_id),title text not null check(length(trim(title)) between 1 and 200),
 note text not null check(length(trim(note)) between 1 and 5000),activity_type text not null default 'manual',created_at timestamptz not null default now()
);
create index customer_activities_owner_idx on "Axelera-Trading-Plus".customer_activities(customer_id,created_at desc);
alter table "Axelera-Trading-Plus".customer_activities enable row level security;
revoke all on "Axelera-Trading-Plus".customer_activities from public,anon,authenticated;
grant select,insert on "Axelera-Trading-Plus".customer_activities to service_role;

create function public.agent_support_mutation(p_actor text,p_operation text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; prior "Axelera-Trading-Plus".workflow_requests; target "Axelera-Trading-Plus".users;
 result jsonb; cid text; item jsonb; task_count integer:=0;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if p_request_key is null or length(p_request_key) not between 8 and 200 then raise exception 'Request key required'; end if;
 perform pg_advisory_xact_lock(hashtextextended('support:'||p_actor||':'||p_request_key,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
  if prior.operation<>'support:'||p_operation or prior.payload<>p_data then raise exception using errcode='23505',message='Request key reused'; end if;
  return prior.result;
 end if;
 if p_operation='todo_create' then
  if u.role not in ('agent','manager','executive','admin') then raise exception using errcode='42501',message='Access denied'; end if;
  if length(trim(coalesce(p_data->>'title',''))) not between 1 and 500 or p_data->>'priority' not in ('Low','Medium','High','Normal','Important','Urgent') then raise exception 'Invalid todo'; end if;
  insert into "Axelera-Trading-Plus".agent_todos(agent_id,title,due_date,priority) values(p_actor,trim(p_data->>'title'),(p_data->>'due_date')::date,p_data->>'priority') returning to_jsonb(agent_todos.*) into item;
  result:=jsonb_build_object('ok',true,'task',item);
 elsif p_operation='customer_activity' then
  cid:=p_data->>'customer_id';
  if u.role<>'agent' or not ("Axelera-Trading-Plus".can_access_customer(p_actor,cid) or exists(select 1 from "Axelera-Trading-Plus".agent_complaints where agent_id=p_actor and customer_id=cid)) then raise exception using errcode='42501',message='Customer not accessible'; end if;
  insert into "Axelera-Trading-Plus".customer_activities(customer_id,actor_id,title,note,activity_type)
   values(cid,p_actor,p_data->>'title',p_data->>'note',coalesce(p_data->>'activity_type','manual')) returning to_jsonb(customer_activities.*) into item;
  result:=jsonb_build_object('ok',true,'activity',item||jsonb_build_object('type',item->>'activity_type','timestamp',item->>'created_at','created_by_name',u.name));
 elsif p_operation='task_create' then
  if u.role not in ('manager','admin','executive') then raise exception using errcode='42501',message='Task management required'; end if;
  if length(trim(coalesce(p_data->>'message',''))) not between 1 and 5000 then raise exception 'Task message required'; end if;
  for target in select * from "Axelera-Trading-Plus".users where role='agent' and is_active
   and (u.role<>'manager' or manager_id=p_actor) and (p_data->>'recipient_id'='all' or _id=p_data->>'recipient_id') loop
   cid:=nullif(p_data->>'customer_id','');
   if cid is not null and not exists(select 1 from "Axelera-Trading-Plus".customers where _id=cid and agent_id=target._id) then raise exception 'Customer is not owned by this agent'; end if;
   insert into "Axelera-Trading-Plus".agent_tasks(agent_id,title,message,created_by,customer_id,image_url,due_date,priority)
    values(target._id,left(trim(p_data->>'message'),200),p_data->>'message',p_actor,cid,nullif(p_data->>'image_url',''),nullif(p_data->>'due_date','')::date,coalesce(p_data->>'priority','Normal'));
   task_count:=task_count+1;
  end loop;
  if task_count=0 then raise exception using errcode='42501',message='No accessible agent recipients'; end if;
  result:=jsonb_build_object('ok',true,'count',task_count);
 else raise exception 'Unsupported support operation'; end if;
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,'support:'||p_operation,p_data,result,now());
 return result;
end; $$;

create function public.agent_customer_timeline(p_actor text,p_customer text default null,p_phone text default null)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; c "Axelera-Trading-Plus".customers; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role<>'agent' then raise exception using errcode='42501',message='Agent required'; end if;
 select cust.* into c from "Axelera-Trading-Plus".customers cust where
  (case when p_customer is not null then cust._id=p_customer else cust.phone_number=p_phone end)
  and (cust.agent_id=p_actor or exists(select 1 from "Axelera-Trading-Plus".agent_complaints cmp where cmp.agent_id=p_actor and cmp.customer_id=cust._id)) order by cust._id limit 1;
 if not found then raise exception using errcode='42501',message='Customer not accessible'; end if;
 with timeline as (
  select p.created_at ts,jsonb_build_object('type','payment','timestamp',p.created_at,'date',p.date,'amount',p.amount,'method',p.method,'payment_type',p.payment_type,'product_name',p.product_name,'note',p.note) doc from "Axelera-Trading-Plus".payments p where p.customer_id=c._id and p.voided_at is null
  union all select p.created_at,jsonb_build_object('type','package','timestamp',p.created_at,'submitted_at',p.created_at,'status',p.status,'product_name',purchase.product_name) from "Axelera-Trading-Plus".packages p join "Axelera-Trading-Plus".customer_purchases purchase on purchase._id=p.purchase_id where p.customer_id=c._id
  union all select cmp.created_at,jsonb_build_object('type','complaint','timestamp',cmp.created_at,'ticket_no',coalesce(cmp.ticket_no,cmp._id),'issue_type',cmp.title,'description',cmp.description,'status',cmp.status,'channel',cmp.channel) from "Axelera-Trading-Plus".agent_complaints cmp where cmp.customer_id=c._id and cmp.agent_id=p_actor
  union all select a.created_at,jsonb_build_object('type',a.activity_type,'timestamp',a.created_at,'title',a.title,'note',a.note,'created_by_name',person.name) from "Axelera-Trading-Plus".customer_activities a join "Axelera-Trading-Plus".users person on person._id=a.actor_id where a.customer_id=c._id
 ) select jsonb_build_object('ok',true,'customer',jsonb_build_object('id',c._id,'_id',c._id,'name',c.name,'phone_number',c.phone_number),
  'activities',coalesce((select jsonb_agg(doc order by ts desc) from timeline),'[]'::jsonb)) into result;
 return result;
end; $$;
create function public.agent_pending_receipts(p_actor text)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
begin
 perform "Axelera-Trading-Plus".workflow_actor(p_actor);
 if public.printer_enabled(p_actor) is distinct from true then raise exception using errcode='42501',message='Printer access required'; end if;
 return (with pending as (
  select p._id,p.created_at from "Axelera-Trading-Plus".payments p where p.recorded_by_agent_id=p_actor and p.voided_at is null
   and p.created_at>=(now() at time zone 'Africa/Accra')::date
   and not exists(select 1 from "Axelera-Trading-Plus".receipt_prints r where r.payment_id=p._id and r.status='printed')
 ) select jsonb_build_object('count',(select count(*) from pending),'ids',coalesce((select jsonb_agg(_id order by created_at desc,_id) from (select * from pending order by created_at desc,_id limit 30) p),'[]'::jsonb)));
end; $$;
create function public.printer_access_listing(p_actor text,p_search text default '',p_branch text default '',p_after text default '')
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role<>'executive' then raise exception using errcode='42501',message='Executive required'; end if;
 with agents as (
  select a._id id,a.name,a.username,coalesce(nullif(trim(a.branch),''),m.branch,'') branch,
    individual.enabled override,coalesce(individual.enabled,branch_grant.enabled,false) enabled
  from "Axelera-Trading-Plus".users a left join "Axelera-Trading-Plus".users m on m._id=a.manager_id
  left join "Axelera-Trading-Plus".printer_access individual on individual.scope='agent' and individual.target=a._id
  left join "Axelera-Trading-Plus".printer_access branch_grant on branch_grant.scope='branch' and branch_grant.target=coalesce(nullif(trim(a.branch),''),m.branch,'')
  where a.role='agent'
 ), page as (
  select * from agents where (p_search='' or position(lower(p_search) in lower(name||' '||username||' '||branch||' '||id))>0)
   and (p_branch='' or branch=p_branch) and (p_after='' or id>p_after) order by id limit 26
 ), branches as (
  select distinct trim(branch) name from "Axelera-Trading-Plus".users where role in ('manager','agent') and nullif(trim(branch),'') is not null
 ) select jsonb_build_object('agents',coalesce((select jsonb_agg(to_jsonb(a) order by id) from (select * from page order by id limit 25) a),'[]'::jsonb),
  'next_cursor',case when (select count(*) from page)>25 then (select id from page order by id offset 24 limit 1) else null end,
  'branches',coalesce((select jsonb_agg(jsonb_build_object('name',b.name,'enabled',coalesce(p.enabled,false)) order by name) from branches b left join "Axelera-Trading-Plus".printer_access p on p.scope='branch' and p.target=b.name),'[]'::jsonb)) into result;
 return result;
end; $$;
revoke all on function public.agent_support_mutation(text,text,text,jsonb),public.agent_customer_timeline(text,text,text),public.agent_pending_receipts(text),public.printer_access_listing(text,text,text,text) from public,anon,authenticated;
grant execute on function public.agent_support_mutation(text,text,text,jsonb),public.agent_customer_timeline(text,text,text),public.agent_pending_receipts(text),public.printer_access_listing(text,text,text,text) to service_role;
notify pgrst,'reload schema';
