create table "Axelera-Trading-Plus".undelivered_items (
 _id uuid primary key default gen_random_uuid(),purchase_id text not null references "Axelera-Trading-Plus".customer_purchases(_id),
 customer_id text not null references "Axelera-Trading-Plus".customers(_id),product_index integer not null,
 agent_id text not null references "Axelera-Trading-Plus".users(_id),manager_id text not null references "Axelera-Trading-Plus".users(_id),
 manager_branch text,expected_delivery_date date,note text not null default '' check(length(note)<=2000),
 status text not null default 'pending' check(status in ('pending','preparing','products_in','delivered')),
 version integer not null default 0,inventory_sent_at timestamptz,inventory_reason text not null default '',
 inventory_updated_by text,inventory_updated_by_name text,inventory_updated_at timestamptz,
 delivered_at timestamptz,delivery_evidence jsonb,history jsonb not null default '[]'::jsonb,
 created_at timestamptz not null default now(),updated_at timestamptz not null default now()
);
create unique index undelivered_open_purchase_idx on "Axelera-Trading-Plus".undelivered_items(purchase_id) where status<>'delivered';
create index undelivered_agent_idx on "Axelera-Trading-Plus".undelivered_items(agent_id,status,created_at desc);
create index undelivered_manager_idx on "Axelera-Trading-Plus".undelivered_items(manager_id,status,created_at desc);
create index undelivered_inventory_idx on "Axelera-Trading-Plus".undelivered_items(manager_branch,status,created_at desc) where inventory_sent_at is not null;
create table "Axelera-Trading-Plus".undelivered_item_lines (
 id uuid primary key default gen_random_uuid(),record_id uuid not null references "Axelera-Trading-Plus".undelivered_items(_id),
 product_id text references "Axelera-Trading-Plus".products(_id),name text not null check(length(trim(name)) between 1 and 200),
 quantity integer not null check(quantity between 1 and 9999),unique(record_id,product_id)
);
do $$ declare t text; begin
 foreach t in array array['undelivered_items','undelivered_item_lines'] loop
  execute format('alter table %I.%I enable row level security','Axelera-Trading-Plus',t);
  execute format('revoke all on %I.%I from public,anon,authenticated','Axelera-Trading-Plus',t);
  execute format('grant select,insert,update,delete on %I.%I to service_role','Axelera-Trading-Plus',t);
 end loop;
end $$;
create function "Axelera-Trading-Plus".can_access_undelivered(p_actor text,p_record uuid)
returns boolean language sql stable security invoker set search_path='' as $$
 select exists(select 1 from "Axelera-Trading-Plus".undelivered_items r join "Axelera-Trading-Plus".users u on u._id=p_actor
 where r._id=p_record and ((u.role='agent' and r.agent_id=p_actor) or (u.role='manager' and r.manager_id=p_actor)
  or u.role in ('admin','executive') or (u.role='inventory' and r.inventory_sent_at is not null and r.manager_branch=u.branch)));
$$;

create function public.undelivered_mutation(p_actor text,p_operation text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; manager "Axelera-Trading-Plus".users;
 prior "Axelera-Trading-Plus".workflow_requests; item "Axelera-Trading-Plus".undelivered_items;
 purchase "Axelera-Trading-Plus".customer_purchases; customer "Axelera-Trading-Plus".customers;
 product "Axelera-Trading-Plus".products; line jsonb; record_id uuid; result jsonb; status text;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('agent','manager','inventory','admin','executive') then raise exception using errcode='42501',message='Access denied'; end if;
 if p_request_key is null or length(p_request_key) not between 8 and 200 then raise exception 'Request key required'; end if;
 perform pg_advisory_xact_lock(hashtextextended('undelivered-request:'||p_actor||':'||p_request_key,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
  if prior.operation<>'undelivered:'||p_operation or prior.payload<>p_data then raise exception using errcode='23505',message='Request key reused'; end if;
  return prior.result;
 end if;
 if p_operation='create' then
  if u.role<>'agent' then raise exception using errcode='42501',message='Agent required'; end if;
  select * into customer from "Axelera-Trading-Plus".customers where _id=p_data->>'customer_id' and agent_id=p_actor and not archived for update;
  if not found then raise exception using errcode='42501',message='Customer not accessible'; end if;
  select * into purchase from "Axelera-Trading-Plus".customer_purchases where customer_id=customer._id and product_index=(p_data->>'product_index')::integer;
  if not found or purchase.status in ('delivered','closed','cancelled') then raise exception 'Card is not open'; end if;
  select * into manager from "Axelera-Trading-Plus".users where _id=u.manager_id and role='manager' and is_active;
  if not found then raise exception 'An assigned manager is required'; end if;
  if jsonb_typeof(p_data->'components') is distinct from 'array' or jsonb_typeof(p_data->'manual_items') is distinct from 'array'
   or jsonb_array_length(p_data->'components')+jsonb_array_length(p_data->'manual_items') not between 1 and 50 then raise exception 'Select 1 to 50 missing products'; end if;
  insert into "Axelera-Trading-Plus".undelivered_items(purchase_id,customer_id,product_index,agent_id,manager_id,manager_branch,expected_delivery_date,note)
   values(purchase._id,customer._id,purchase.product_index,p_actor,manager._id,manager.branch,nullif(p_data->>'expected_delivery_date','')::date,coalesce(p_data->>'note','')) returning _id into record_id;
  for line in select value from jsonb_array_elements(p_data->'components') loop
   select * into product from "Axelera-Trading-Plus".products where _id=line->>'inventory_id' and active and (manager_id is null or manager_id=manager._id);
   if not found then raise exception 'Choose a valid branch inventory product'; end if;
   insert into "Axelera-Trading-Plus".undelivered_item_lines(record_id,product_id,name,quantity) values(record_id,product._id,product.name,(line->>'undelivered_qty')::integer);
  end loop;
  for line in select value from jsonb_array_elements(p_data->'manual_items') loop
   insert into "Axelera-Trading-Plus".undelivered_item_lines(record_id,name,quantity) values(record_id,trim(line->>'name'),(line->>'undelivered_qty')::integer);
  end loop;
  status:='pending';
 else
  record_id:=(p_data->>'id')::uuid;
  if not "Axelera-Trading-Plus".can_access_undelivered(p_actor,record_id) then raise exception using errcode='42501',message='Record not accessible'; end if;
  select * into item from "Axelera-Trading-Plus".undelivered_items where _id=record_id for update;
  if item.status='delivered' then
   if p_operation='status' and p_data->>'status'='delivered' then return jsonb_build_object('ok',true,'message','Already delivered.'); end if;
   raise exception 'Delivered records cannot be changed';
  end if;
  if p_data ? 'version' and (p_data->>'version')::integer<>item.version then raise exception using errcode='23505',message='Record changed. Refresh before updating'; end if;
  status:=item.status;
  if p_operation='send' then
   if u.role<>'manager' then raise exception using errcode='42501',message='Manager required'; end if;
   update "Axelera-Trading-Plus".undelivered_items set inventory_sent_at=coalesce(inventory_sent_at,now()) where _id=record_id;
  elsif p_operation='inventory_update' then
   if u.role not in ('inventory','executive','admin') or item.inventory_sent_at is null then raise exception using errcode='42501',message='Inventory queue required'; end if;
   status:=p_data->>'status';
   if status not in ('pending','preparing','products_in') or length(trim(coalesce(p_data->>'reason',''))) not between 1 and 2000 then raise exception 'A valid status and reason are required'; end if;
   update "Axelera-Trading-Plus".undelivered_items set inventory_reason=trim(p_data->>'reason'),inventory_updated_at=now(),inventory_updated_by=p_actor,inventory_updated_by_name=u.name where _id=record_id;
  elsif p_operation='status' then
   if u.role='inventory' then raise exception using errcode='42501',message='Use inventory update'; end if;
   status:=p_data->>'status';
   if status='delivered' then
    if u.role='agent' and not exists(select 1 from "Axelera-Trading-Plus".uploaded_images where actor_id=p_actor and url=p_data->>'evidence_url') then raise exception 'An uploaded delivery photo is required'; end if;
    update "Axelera-Trading-Plus".undelivered_items set delivered_at=now(),delivery_evidence=jsonb_build_object('image_url',p_data->>'evidence_url','actor_id',p_actor,'captured_at',now()) where _id=record_id;
   end if;
  else raise exception 'Unsupported missing-product operation'; end if;
 end if;
 if status is null or status not in ('pending','preparing','products_in','delivered') then raise exception 'Invalid status'; end if;
 update "Axelera-Trading-Plus".undelivered_items set status=undelivered_mutation.status,version=version+1,updated_at=now(),history=history||jsonb_build_array(jsonb_build_object('event',p_operation,'status',undelivered_mutation.status,'at',now(),'by',p_actor,'name',u.name,'role',u.role,'reason',p_data->>'reason')) where _id=record_id;
 result:=jsonb_build_object('ok',true,'message','Missing products saved.','id',record_id);
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,'undelivered:'||p_operation,p_data,result,now());
 return result;
end; $$;

create function public.undelivered_workspace(p_actor text,p_filters jsonb default '{}'::jsonb,p_page integer default 1)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('agent','manager','inventory','admin','executive') then raise exception using errcode='42501',message='Access denied'; end if;
 if p_page not between 1 and 100000 then raise exception 'Invalid page'; end if;
 with visible as materialized (
  select r.*,r._id id,c.name customer_name,c.phone_number customer_phone,a.name agent_name,a.branch agent_branch,p.product_name,
   coalesce(r.expected_delivery_date between current_date and current_date+2,false) is_due_soon,
   coalesce(r.expected_delivery_date<current_date,false) is_overdue,
   (select jsonb_agg(jsonb_build_object('inventory_id',l.product_id,'name',l.name,'undelivered_qty',l.quantity,'required_qty',l.quantity,'source',case when l.product_id is null then 'manual' else 'inventory' end) order by l.id) from "Axelera-Trading-Plus".undelivered_item_lines l where l.record_id=r._id) undelivered_items
  from "Axelera-Trading-Plus".undelivered_items r join "Axelera-Trading-Plus".customers c on c._id=r.customer_id
  join "Axelera-Trading-Plus".customer_purchases p on p._id=r.purchase_id join "Axelera-Trading-Plus".users a on a._id=r.agent_id
  where "Axelera-Trading-Plus".can_access_undelivered(p_actor,r._id)
 ), filtered as (
  select * from visible where
   (coalesce(p_filters->>'status','open')='all' or (coalesce(p_filters->>'status','open')='open' and status<>'delivered') or status=p_filters->>'status')
   and (nullif(p_filters->>'from','') is null or created_at>=(p_filters->>'from')::date)
   and (nullif(p_filters->>'to','') is null or created_at<(p_filters->>'to')::date+1)
   and (nullif(p_filters->>'id','') is null or _id=(p_filters->>'id')::uuid)
   and (coalesce(p_filters->>'inventory_queue','')<>'1' or inventory_sent_at is not null)
   and (u.role not in ('admin','executive','inventory') or nullif(p_filters->>'branch','') is null or manager_branch=p_filters->>'branch')
   and (u.role not in ('admin','executive','inventory') or nullif(p_filters->>'manager_id','') is null or manager_id=p_filters->>'manager_id')
 ) select jsonb_build_object('total',(select count(*) from filtered),
  'rows',coalesce((select jsonb_agg(to_jsonb(r) order by created_at desc,_id) from (select * from filtered order by created_at desc,_id offset (p_page-1)*30 limit 30) r),'[]'::jsonb),
  'counts',jsonb_build_object('pending_total',(select count(*) from visible where status<>'delivered'),'due_soon',(select count(*) from visible where status<>'delivered' and is_due_soon),'overdue',(select count(*) from visible where status<>'delivered' and is_overdue)),
  'branches',coalesce((select jsonb_agg(branch order by branch) from (select distinct manager_branch branch from visible where manager_branch is not null) b),'[]'::jsonb)) into result;
 return result;
end; $$;
revoke all on function "Axelera-Trading-Plus".can_access_undelivered(text,uuid),public.undelivered_workspace(text,jsonb,integer),public.undelivered_mutation(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function "Axelera-Trading-Plus".can_access_undelivered(text,uuid),public.undelivered_workspace(text,jsonb,integer),public.undelivered_mutation(text,text,text,jsonb) to service_role;
notify pgrst,'reload schema';
