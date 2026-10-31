create table "Axelera-Trading-Plus".activations (
 _id uuid primary key default gen_random_uuid(),title text not null check(length(trim(title)) between 1 and 200),
 location text not null check(length(trim(location)) between 1 and 500),activation_at timestamptz not null,
 notes text not null default '',status text not null default 'upcoming' check(status in ('upcoming','closed','cancelled')),
 leader_id text references "Axelera-Trading-Plus".users(_id),leader_assigned_at timestamptz,
 leader_location_required boolean not null default false,started_at timestamptz,ended_at timestamptz,
 created_by text not null references "Axelera-Trading-Plus".users(_id),created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 check(ended_at is null or started_at is not null)
);
create index activations_time_idx on "Axelera-Trading-Plus".activations(status,activation_at);
create table "Axelera-Trading-Plus".activation_rsvps (
 activation_id uuid not null references "Axelera-Trading-Plus".activations(_id),user_id text not null references "Axelera-Trading-Plus".users(_id),
 status text not null check(status in ('pending','approved','rejected')),requested_at timestamptz not null default now(),
 reviewed_at timestamptz,reviewed_by text references "Axelera-Trading-Plus".users(_id),primary key(activation_id,user_id)
);
create index activation_rsvps_user_idx on "Axelera-Trading-Plus".activation_rsvps(user_id,status,activation_id);
create table "Axelera-Trading-Plus".activation_leaders (
 id uuid primary key default gen_random_uuid(),activation_id uuid not null references "Axelera-Trading-Plus".activations(_id),
 leader_id text not null references "Axelera-Trading-Plus".users(_id),assigned_at timestamptz not null default now(),ended_at timestamptz
);
create index activation_leaders_owner_idx on "Axelera-Trading-Plus".activation_leaders(activation_id,leader_id);
create table "Axelera-Trading-Plus".activation_customers (
 customer_id text primary key references "Axelera-Trading-Plus".customers(_id),activation_id uuid not null references "Axelera-Trading-Plus".activations(_id),
 registered_by text not null references "Axelera-Trading-Plus".users(_id),leader_id text references "Axelera-Trading-Plus".users(_id),
 money_taken_at timestamptz,money_taken_by text references "Axelera-Trading-Plus".users(_id),created_at timestamptz not null default now()
);
create index activation_customers_event_idx on "Axelera-Trading-Plus".activation_customers(activation_id,registered_by);
create index activation_customers_leader_idx on "Axelera-Trading-Plus".activation_customers(activation_id,leader_id);
create table "Axelera-Trading-Plus".activation_locations (
 id uuid primary key default gen_random_uuid(),activation_id uuid not null references "Axelera-Trading-Plus".activations(_id),
 leader_id text not null references "Axelera-Trading-Plus".users(_id),latitude double precision not null check(latitude between -90 and 90),
 longitude double precision not null check(longitude between -180 and 180),accuracy double precision not null check(accuracy>=0 and accuracy<'Infinity'::float8),
 source text not null default 'browser',recorded_at timestamptz not null default now()
);
create index activation_locations_time_idx on "Axelera-Trading-Plus".activation_locations(activation_id,recorded_at desc);
do $$ declare t text; begin
 foreach t in array array['activations','activation_rsvps','activation_leaders','activation_customers','activation_locations'] loop
  execute format('alter table %I.%I enable row level security','Axelera-Trading-Plus',t);
  execute format('revoke all on %I.%I from public,anon,authenticated','Axelera-Trading-Plus',t);
  execute format('grant select,insert,update,delete on %I.%I to service_role','Axelera-Trading-Plus',t);
 end loop;
end $$;

create function public.activation_mutation(p_actor text,p_operation text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; a "Axelera-Trading-Plus".activations;
 prior "Axelera-Trading-Plus".workflow_requests; result jsonb; aid uuid; recipient text; cid text; original_user "Axelera-Trading-Plus".users;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('admin','agent','manager') then raise exception using errcode='42501',message='Activation access denied'; end if;
 if p_request_key is null or length(p_request_key) not between 8 and 200 then raise exception 'Request key required'; end if;
 perform pg_advisory_xact_lock(hashtextextended('activation-request:'||p_actor||':'||p_request_key,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
  if prior.operation<>'activation:'||p_operation or prior.payload<>p_data then raise exception using errcode='23505',message='Request key reused'; end if;
  return prior.result;
 end if;
 if p_operation='create' then
  if u.role<>'admin' then raise exception using errcode='42501',message='Admin required'; end if;
  insert into "Axelera-Trading-Plus".activations(title,location,activation_at,notes,created_by)
   values(trim(p_data->>'title'),trim(p_data->>'location'),(p_data->>'activationDateTime')::timestamptz,coalesce(p_data->>'notes',''),p_actor) returning _id into aid;
 else
  aid:=(p_data->>'activation_id')::uuid;
  select * into a from "Axelera-Trading-Plus".activations where _id=aid for update;
  if not found then raise exception 'Activation not found'; end if;
  if p_operation in ('edit','start','end','close','cancel','delete','leader','approve','reject') and u.role<>'admin' then raise exception using errcode='42501',message='Admin required'; end if;
  if p_operation='request' then
   if u.role not in ('agent','manager') then raise exception using errcode='42501',message='Agent or manager required'; end if;
   if a.status<>'upcoming' or a.ended_at is not null or a.activation_at::date<current_date then raise exception 'Activation is no longer accepting requests'; end if;
   insert into "Axelera-Trading-Plus".activation_rsvps(activation_id,user_id,status) values(aid,p_actor,'pending')
    on conflict(activation_id,user_id) do update set status=case when activation_rsvps.status='approved' then 'approved' else 'pending' end,requested_at=now();
  elsif p_operation in ('approve','reject') then
   if a.status<>'upcoming' or a.ended_at is not null then raise exception 'Activation closed'; end if;
   update "Axelera-Trading-Plus".activation_rsvps set status=case when p_operation='approve' then 'approved' else 'rejected' end,reviewed_at=now(),reviewed_by=p_actor where activation_id=aid and user_id=p_data->>'user_id';
   if not found then raise exception 'Request not found'; end if;
   if p_operation='reject' and a.leader_id=p_data->>'user_id' then raise exception 'Clear the leader before rejecting their request'; end if;
  elsif p_operation='edit' then
   if a.started_at is not null or a.status<>'upcoming' then raise exception 'Only unstarted activations can be edited'; end if;
   update "Axelera-Trading-Plus".activations set title=trim(coalesce(p_data->>'title',title)),location=trim(coalesce(p_data->>'location',location)),activation_at=coalesce((p_data->>'activationDateTime')::timestamptz,activation_at),notes=coalesce(p_data->>'notes',notes) where _id=aid;
  elsif p_operation='leader' then
   if a.ended_at is not null or a.status<>'upcoming' then raise exception 'Activation ended'; end if;
   recipient:=nullif(p_data->>'leaderId','');
   if recipient is not null and not exists(select 1 from "Axelera-Trading-Plus".activation_rsvps where activation_id=aid and user_id=recipient and status='approved') then raise exception 'Leader must be an approved attendee'; end if;
   update "Axelera-Trading-Plus".activation_leaders set ended_at=now() where activation_id=aid and ended_at is null;
   if recipient is not null then insert into "Axelera-Trading-Plus".activation_leaders(activation_id,leader_id) values(aid,recipient); end if;
   update "Axelera-Trading-Plus".activations set leader_id=recipient,leader_assigned_at=case when recipient is null then null else now() end,leader_location_required=recipient is not null where _id=aid;
  elsif p_operation='start' then
   if a.status<>'upcoming' or a.started_at is not null or a.activation_at::date<>current_date then raise exception 'Activation can start only on its scheduled day'; end if;
   update "Axelera-Trading-Plus".activations set started_at=now() where _id=aid;
  elsif p_operation in ('end','close','cancel','delete') then
   if p_operation='delete' and exists(select 1 from "Axelera-Trading-Plus".activation_customers where activation_id=aid) then raise exception 'Activation with customers cannot be deleted; close it instead'; end if;
   if p_operation='end' and a.started_at is null then raise exception 'Start activation first'; end if;
   update "Axelera-Trading-Plus".activations set ended_at=case when started_at is null then null else coalesce(ended_at,now()) end,status=case when p_operation in ('cancel','delete') then 'cancelled' else 'closed' end,leader_location_required=false where _id=aid;
   update "Axelera-Trading-Plus".activation_leaders set ended_at=coalesce(ended_at,now()) where activation_id=aid;
  elsif p_operation='location' then
   if a.leader_id is distinct from p_actor or a.started_at is null or a.ended_at is not null or a.status<>'upcoming' or not a.leader_location_required then raise exception using errcode='42501',message='Running activation leader required'; end if;
   insert into "Axelera-Trading-Plus".activation_locations(activation_id,leader_id,latitude,longitude,accuracy,source)
    values(aid,p_actor,(p_data->>'latitude')::float8,(p_data->>'longitude')::float8,(p_data->>'accuracy')::float8,left(coalesce(p_data->>'source','browser'),100));
  elsif p_operation='money_taken' then
   if a.leader_id is distinct from p_actor then raise exception using errcode='42501',message='Current activation leader required'; end if;
   update "Axelera-Trading-Plus".activation_customers set money_taken_at=coalesce(money_taken_at,now()),money_taken_by=p_actor where activation_id=aid and customer_id=p_data->>'customer_id' and leader_id=p_actor;
   if not found then raise exception using errcode='42501',message='Customer not in your leader period'; end if;
  elsif p_operation='customer_create' then
   if a.status<>'upcoming' or a.started_at is null or a.ended_at is not null or not exists(select 1 from "Axelera-Trading-Plus".activation_rsvps where activation_id=aid and user_id=p_actor and status='approved') then raise exception using errcode='42501',message='Approved running activation membership required'; end if;
   result:=public.agent_mutation(p_actor,'customer_create','act-customer:'||md5(p_request_key),p_data-'activation_id');
   cid:=result->>'customer_id';
   insert into "Axelera-Trading-Plus".activation_customers(customer_id,activation_id,registered_by,leader_id) values(cid,aid,p_actor,a.leader_id);
  else raise exception 'Unsupported activation operation'; end if;
  update "Axelera-Trading-Plus".activations set updated_at=now() where _id=aid;
 end if;
 result:=coalesce(result,'{}'::jsonb)||jsonb_build_object('ok',true,'id',aid,'message','Activation updated.');
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,'activation:'||p_operation,p_data,result,now());
 return result;
end; $$;

create function public.activation_workspace(p_actor text,p_id uuid default null,p_view text default '',p_search text default '')
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('admin','manager','agent') then raise exception using errcode='42501',message='Activation access denied'; end if;
 if p_view not in ('','upcoming','past') or length(p_search)>200 then raise exception 'Invalid filters'; end if;
 with visible as materialized (
  select a.*,leader.name leader_name,creator.role creator_role,
   exists(select 1 from "Axelera-Trading-Plus".activation_rsvps r where r.activation_id=a._id and r.user_id=p_actor and r.status='approved') member,
   exists(select 1 from "Axelera-Trading-Plus".activation_leaders h where h.activation_id=a._id and h.leader_id=p_actor) was_leader,
   coalesce((select status from "Axelera-Trading-Plus".activation_rsvps r where r.activation_id=a._id and r.user_id=p_actor),'none') my_status
  from "Axelera-Trading-Plus".activations a left join "Axelera-Trading-Plus".users leader on leader._id=a.leader_id join "Axelera-Trading-Plus".users creator on creator._id=a.created_by
 ), filtered as materialized (
  select * from visible a where (p_id is null or a._id=p_id)
   and (u.role='admin' or (a.status='upcoming' and a.ended_at is null and a.activation_at::date>=current_date) or member or was_leader)
   and (p_view='' or (p_view='upcoming' and a.status='upcoming' and a.ended_at is null and a.activation_at::date>=current_date)
    or (p_view='past' and (a.status<>'upcoming' or a.ended_at is not null or a.activation_at::date<current_date) and (u.role='admin' or member or was_leader)))
   and (p_search='' or position(lower(p_search) in lower(a.title||' '||a.location||' '||a.notes))>0)
 ), report_rows as (
  select ac.*,c.name customer_name,c.phone_number,c.date_registered,registrar.name agent_name,
   coalesce((select string_agg(p.product_name,', ' order by p.product_index) from "Axelera-Trading-Plus".customer_purchases p where p.customer_id=c._id),'No product assigned') products_label,
   (select count(*) from "Axelera-Trading-Plus".customer_purchases p where p.customer_id=c._id) product_total,
   coalesce((select sum(total_price) from "Axelera-Trading-Plus".customer_purchases p where p.customer_id=c._id),0) product_value,
   coalesce((select sum(case when p.payment_type='WITHDRAWAL' then -p.amount else p.amount end) from "Axelera-Trading-Plus".payments p where p.customer_id=c._id and p.voided_at is null),0) payment_total
  from "Axelera-Trading-Plus".activation_customers ac join filtered a on a._id=ac.activation_id
  join "Axelera-Trading-Plus".customers c on c._id=ac.customer_id join "Axelera-Trading-Plus".users registrar on registrar._id=ac.registered_by
  where u.role='admin' or (a.member and ac.registered_by=p_actor) or (a.was_leader and ac.leader_id=p_actor)
 ) select jsonb_build_object('activations',coalesce((select jsonb_agg(to_jsonb(a) order by activation_at,_id) from filtered a),'[]'::jsonb),
  'people',coalesce((select jsonb_agg(jsonb_build_object('activationId',r.activation_id,'userId',r.user_id,'name',p.name,'role',p.role,'branch',p.branch,
    'status',r.status,'requestedAt',r.requested_at,'reviewedAt',r.reviewed_at) order by r.requested_at,r.user_id)
    from "Axelera-Trading-Plus".activation_rsvps r join filtered a on a._id=r.activation_id join "Axelera-Trading-Plus".users p on p._id=r.user_id
    where u.role='admin' or r.status='approved' or r.user_id=p_actor),'[]'::jsonb),
  'counts',coalesce((select jsonb_agg(jsonb_build_object('activation_id',r.activation_id,'status',r.status,'count',r.cnt)) from
    (select r.activation_id,r.status,count(*) cnt from "Axelera-Trading-Plus".activation_rsvps r join filtered a on a._id=r.activation_id group by r.activation_id,r.status) r),'[]'::jsonb),
  'customers',coalesce((select jsonb_agg(to_jsonb(c) order by created_at,customer_id) from report_rows c),'[]'::jsonb),
  'leaders',coalesce((select jsonb_agg(to_jsonb(h) order by assigned_at) from "Axelera-Trading-Plus".activation_leaders h join filtered a on a._id=h.activation_id where u.role='admin' or h.leader_id=p_actor),'[]'::jsonb),
  'locations',case when u.role='admin' and p_id is not null then coalesce((select jsonb_agg(to_jsonb(l) order by recorded_at desc) from
    (select * from "Axelera-Trading-Plus".activation_locations where activation_id=p_id order by recorded_at desc limit 100) l),'[]'::jsonb) else '[]'::jsonb end) into result;
 return result;
end; $$;
revoke all on function public.activation_workspace(text,uuid,text,text),public.activation_mutation(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.activation_workspace(text,uuid,text,text),public.activation_mutation(text,text,text,jsonb) to service_role;
notify pgrst,'reload schema';
