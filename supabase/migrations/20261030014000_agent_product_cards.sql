create table "Axelera-Trading-Plus".product_card_catalog (
 product_id text primary key references "Axelera-Trading-Plus".products(_id),
 executive_available_qty integer not null default 0 check(executive_available_qty>=0),
 active boolean not null default true,updated_at timestamptz not null default now()
);
create table "Axelera-Trading-Plus".product_card_balance (
 holder_id text not null references "Axelera-Trading-Plus".users(_id),
 product_id text not null references "Axelera-Trading-Plus".product_card_catalog(product_id),
 available_qty integer not null default 0 check(available_qty>=0),
 received_qty integer not null default 0 check(received_qty>=0),
 consumed_qty integer not null default 0 check(consumed_qty>=0),
 transferred_out_qty integer not null default 0 check(transferred_out_qty>=0),
 updated_at timestamptz not null default now(),primary key(holder_id,product_id)
);
create index card_balance_product_idx on "Axelera-Trading-Plus".product_card_balance(product_id);
create table "Axelera-Trading-Plus".product_card_consumption (
 sale_ref text primary key,product_id text not null references "Axelera-Trading-Plus".product_card_catalog(product_id),
 agent_id text not null references "Axelera-Trading-Plus".users(_id),
 purchase_id text unique references "Axelera-Trading-Plus".customer_purchases(_id),
 quantity integer not null check(quantity>0),from_stock integer not null check(from_stock>=0),
 shortage_qty integer generated always as(quantity-from_stock) stored check(shortage_qty>=0),
 source text not null,created_at timestamptz not null default now()
);
create index card_consumption_agent_idx on "Axelera-Trading-Plus".product_card_consumption(agent_id,product_id,created_at desc);
create table "Axelera-Trading-Plus".product_card_events (
 id uuid primary key default gen_random_uuid(),actor_id text not null references "Axelera-Trading-Plus".users(_id),
 product_id text not null references "Axelera-Trading-Plus".product_card_catalog(product_id),
 event_type text not null,from_id text,to_id text,quantity integer not null,
 note text not null default '',created_at timestamptz not null default now()
);
create index card_events_actor_idx on "Axelera-Trading-Plus".product_card_events(actor_id,created_at desc);
create index card_events_to_idx on "Axelera-Trading-Plus".product_card_events(to_id,created_at desc);
do $$ declare t text; begin
 foreach t in array array['product_card_catalog','product_card_balance','product_card_consumption','product_card_events'] loop
  execute format('alter table %I.%I enable row level security','Axelera-Trading-Plus',t);
  execute format('revoke all on %I.%I from public,anon,authenticated','Axelera-Trading-Plus',t);
  execute format('grant select,insert,update,delete on %I.%I to service_role','Axelera-Trading-Plus',t);
 end loop;
end $$;

-- Card-linked sales retain the existing policy: record shortages without blocking
-- the sale. The available stock never becomes negative. Purchase retries cannot
-- consume twice because the sale reference and purchase ID are unique.
create function "Axelera-Trading-Plus".consume_purchase_card()
returns trigger language plpgsql security invoker set search_path='' as $$
declare owner_id text; available integer; used integer; qty integer;
begin
 if new.product_id is null then return new; end if;
 perform 1 from "Axelera-Trading-Plus".product_card_catalog where product_id=new.product_id and active for update;
 if not found then return new; end if;
 select coalesce(new.agent_id,c.agent_id) into owner_id from "Axelera-Trading-Plus".customers c where c._id=new.customer_id;
 if not exists(select 1 from "Axelera-Trading-Plus".users where _id=owner_id and role='agent') then return new; end if;
 qty:=ceil(new.quantity)::integer;
 insert into "Axelera-Trading-Plus".product_card_balance(holder_id,product_id) values(owner_id,new.product_id) on conflict do nothing;
 select available_qty into available from "Axelera-Trading-Plus".product_card_balance where holder_id=owner_id and product_id=new.product_id for update;
 used:=least(available,qty);
 insert into "Axelera-Trading-Plus".product_card_consumption(sale_ref,product_id,agent_id,purchase_id,quantity,from_stock,source)
  values('purchase:'||new._id,new.product_id,owner_id,new._id,qty,used,'purchase');
 update "Axelera-Trading-Plus".product_card_balance set available_qty=available_qty-used,consumed_qty=consumed_qty+qty,updated_at=now() where holder_id=owner_id and product_id=new.product_id;
 return new;
end; $$;
create trigger purchase_card_consumption after insert on "Axelera-Trading-Plus".customer_purchases for each row execute function "Axelera-Trading-Plus".consume_purchase_card();
revoke all on function "Axelera-Trading-Plus".consume_purchase_card() from public,anon,authenticated;
grant execute on function "Axelera-Trading-Plus".consume_purchase_card() to service_role;

create function public.product_card_mutation(p_actor text,p_operation text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; recipient "Axelera-Trading-Plus".users;
 prior "Axelera-Trading-Plus".workflow_requests; pid text:=p_data->>'product_id';qty integer:=(p_data->>'qty')::integer;
 available integer; item "Axelera-Trading-Plus".product_card_catalog; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('executive','manager','agent') then raise exception using errcode='42501',message='Card access denied'; end if;
 if p_request_key is null or length(p_request_key) not between 8 and 200 then raise exception 'Request key required'; end if;
 if qty is null or qty<0 or qty>1000000 then raise exception 'Invalid quantity'; end if;
 perform pg_advisory_xact_lock(hashtextextended('card-request:'||p_actor||':'||p_request_key,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
  if prior.operation<>'card:'||p_operation or prior.payload<>p_data then raise exception using errcode='23505',message='Request key reused'; end if;
  return prior.result;
 end if;
 if p_operation='save' then
  if u.role<>'executive' then raise exception using errcode='42501',message='Executive required'; end if;
  if not exists(select 1 from "Axelera-Trading-Plus".products where _id=pid and active) then raise exception 'Product not found'; end if;
  insert into "Axelera-Trading-Plus".product_card_catalog(product_id,executive_available_qty) values(pid,qty)
   on conflict(product_id) do update set executive_available_qty=qty,active=true,updated_at=now();
 elsif p_operation='transfer' then
  if qty<1 then raise exception 'Quantity must be positive'; end if;
  if u.role not in ('executive','manager') then raise exception using errcode='42501',message='Transfer access denied'; end if;
  recipient:="Axelera-Trading-Plus".workflow_actor(p_data->>'recipient_id');
  if (u.role='executive' and recipient.role<>'manager') or (u.role='manager' and (recipient.role<>'agent' or recipient.manager_id is distinct from u._id)) then raise exception using errcode='42501',message='Recipient not in your team'; end if;
  select * into item from "Axelera-Trading-Plus".product_card_catalog where product_id=pid and active for update;
  if not found then raise exception 'Product card not found'; end if;
  if u.role='executive' then
   if item.executive_available_qty<qty then raise exception 'Not enough executive cards'; end if;
   update "Axelera-Trading-Plus".product_card_catalog set executive_available_qty=executive_available_qty-qty,updated_at=now() where product_id=pid;
  else
   update "Axelera-Trading-Plus".product_card_balance set available_qty=available_qty-qty,transferred_out_qty=transferred_out_qty+qty,updated_at=now() where holder_id=p_actor and product_id=pid and available_qty>=qty;
   if not found then raise exception 'Not enough manager cards'; end if;
  end if;
  insert into "Axelera-Trading-Plus".product_card_balance(holder_id,product_id,available_qty,received_qty) values(recipient._id,pid,qty,qty)
   on conflict(holder_id,product_id) do update set available_qty=product_card_balance.available_qty+qty,received_qty=product_card_balance.received_qty+qty,updated_at=now();
 elsif p_operation='consume' then
  if u.role<>'agent' then raise exception using errcode='42501',message='Agent required'; end if;
  if qty<1 then raise exception 'Quantity must be positive'; end if;
  perform 1 from "Axelera-Trading-Plus".product_card_catalog where product_id=pid and active for update;
  if not found then raise exception 'Product card not found'; end if;
  update "Axelera-Trading-Plus".product_card_balance set available_qty=available_qty-qty,consumed_qty=consumed_qty+qty,updated_at=now() where holder_id=p_actor and product_id=pid and available_qty>=qty;
  if not found then raise exception 'Not enough available cards'; end if;
  insert into "Axelera-Trading-Plus".product_card_consumption(sale_ref,product_id,agent_id,quantity,from_stock,source) values('manual:'||p_actor||':'||p_request_key,pid,p_actor,qty,qty,'manual');
 else raise exception 'Unsupported card operation'; end if;
 insert into "Axelera-Trading-Plus".product_card_events(actor_id,product_id,event_type,from_id,to_id,quantity,note)
  values(p_actor,pid,p_operation,p_actor,recipient._id,qty,left(coalesce(p_data->>'note',''),1000));
 result:=jsonb_build_object('ok',true,'message','Product cards updated.');
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,'card:'||p_operation,p_data,result,now());
 return result;
end; $$;

create function public.product_card_workspace(p_actor text)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('agent','manager','executive') then raise exception using errcode='42501',message='Card access denied'; end if;
 with people as materialized (
  select _id,name,branch,role,manager_id from "Axelera-Trading-Plus".users where
   (u.role='executive' and role in ('manager','agent')) or _id=p_actor or (u.role='manager' and role='agent' and manager_id=p_actor)
 ), balances as materialized (
  select b.*,p.name holder_name,p.role holder_role,p.branch,p.manager_id,
   (select max(created_at) from "Axelera-Trading-Plus".product_card_consumption c where c.agent_id=b.holder_id and c.product_id=b.product_id) last_used_at
  from "Axelera-Trading-Plus".product_card_balance b join people p on p._id=b.holder_id
 ), catalog as (
  select c.*,p.name product_name,lower(regexp_replace(trim(p.name),'\s+',' ','g')) product_key,p.image_url
  from "Axelera-Trading-Plus".product_card_catalog c join "Axelera-Trading-Plus".products p on p._id=c.product_id
  where c.active and (u.role='executive' or exists(select 1 from balances b where b.product_id=c.product_id))
 ) select jsonb_build_object('cards',coalesce((select jsonb_agg(to_jsonb(c) order by product_name,product_id) from catalog c),'[]'::jsonb),
  'balances',coalesce((select jsonb_agg(to_jsonb(b) order by product_id,holder_id) from balances b),'[]'::jsonb),
  'people',coalesce((select jsonb_agg(to_jsonb(p) order by name,_id) from people p),'[]'::jsonb),
  'product_options',case when u.role='executive' then coalesce((select jsonb_agg(jsonb_build_object('_id',_id,'name',name,'image_url',image_url) order by name,_id) from "Axelera-Trading-Plus".products where active),'[]'::jsonb) else '[]'::jsonb end,
  'events',coalesce((select jsonb_agg(to_jsonb(e) order by created_at desc,id) from
   (select e.*,p.name product_name,sender.role from_role,recipient.role to_role,recipient.name to_name
    from "Axelera-Trading-Plus".product_card_events e join "Axelera-Trading-Plus".products p on p._id=e.product_id
    left join "Axelera-Trading-Plus".users sender on sender._id=e.from_id left join "Axelera-Trading-Plus".users recipient on recipient._id=e.to_id
    where u.role='executive' or e.actor_id=p_actor or e.to_id=p_actor order by created_at desc,id limit 120) e),'[]'::jsonb)) into result;
 return result;
end; $$;
revoke all on function public.product_card_workspace(text),public.product_card_mutation(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.product_card_workspace(text),public.product_card_mutation(text,text,text,jsonb) to service_role;
notify pgrst,'reload schema';
