-- Native relational storage. Every mutation RPC is one PostgreSQL transaction.
alter table "Axelera-Trading-Plus".users add column settings jsonb not null default '{}'::jsonb;
alter table "Axelera-Trading-Plus".customers
    add column phone_number text,
    add column location text,
    add column occupation text,
    add column image_url text,
    add column comment text,
    add column coordinates jsonb,
    add column status text not null default 'active',
    add column lead_stage text not null default 'lead',
    add column archived boolean not null default false,
    add column updated_at timestamptz not null default now();
create index customers_agent_idx on "Axelera-Trading-Plus".customers(agent_id,date_registered desc,_id);
create index customers_manager_idx on "Axelera-Trading-Plus".customers(manager_id);
create index customers_phone_idx on "Axelera-Trading-Plus".customers(phone_number);

create table "Axelera-Trading-Plus".products (
    _id text primary key default substr(replace(gen_random_uuid()::text,'-',''),1,24),
    manager_id text,
    name text not null check(length(trim(name))>0),
    category text not null default 'Others',
    brand text not null default '',
    sku text unique,
    description text not null default '',
    image_url text,
    cash_price numeric(18,2) not null default 0 check(cash_price>=0),
    installment_price numeric(18,2) not null default 0 check(installment_price>=0),
    wholesale_price numeric(18,2) not null default 0 check(wholesale_price>=0),
    reorder_point integer not null default 10 check(reorder_point>=0),
    active boolean not null default true,
    metadata jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);
create index products_manager_idx on "Axelera-Trading-Plus".products(manager_id);
create table "Axelera-Trading-Plus".inventory_locations (
    _id text primary key default substr(replace(gen_random_uuid()::text,'-',''),1,24),
    branch text not null,
    name text not null,
    code text not null unique,
    active boolean not null default true,
    unique(branch,name)
);
create table "Axelera-Trading-Plus".inventory_balances (
    product_id text not null references "Axelera-Trading-Plus".products(_id),
    location_id text not null references "Axelera-Trading-Plus".inventory_locations(_id),
    quantity numeric(18,4) not null default 0 check(quantity>=0),
    reserved numeric(18,4) not null default 0 check(reserved>=0 and reserved<=quantity),
    unit_cost numeric(18,2) not null default 0 check(unit_cost>=0),
    updated_at timestamptz not null default now(),
    primary key(product_id,location_id)
);
create index inventory_balances_location_idx on "Axelera-Trading-Plus".inventory_balances(location_id);
alter table "Axelera-Trading-Plus".customer_purchases
    add column product_index integer,
    add column purchase_type text not null default 'Layaway',
    add column status text not null default 'payment_ongoing',
    add column end_date date,
    add column agent_id text,
    add column manager_id text,
    add column created_at timestamptz not null default now(),
    add constraint purchases_product_fk foreign key(product_id) references "Axelera-Trading-Plus".products(_id),
    add constraint purchases_customer_index_unique unique(customer_id,product_index);
create index purchases_product_idx on "Axelera-Trading-Plus".customer_purchases(product_id);
alter table "Axelera-Trading-Plus".payments
    add column purchase_id text references "Axelera-Trading-Plus".customer_purchases(_id),
    add column product_index integer,
    add column product_name text,
    add column method text not null default 'Cash',
    add column recorded_by_agent_id text,
    add column idempotency_key text unique,
    add column paystack_reference text unique,
    add column note text not null default '',
    add column voided_at timestamptz;
create index payments_purchase_idx on "Axelera-Trading-Plus".payments(purchase_id);
create index payments_agent_date_idx on "Axelera-Trading-Plus".payments(agent_id,date);
create table "Axelera-Trading-Plus".agent_cash_ledger (
    id uuid primary key default gen_random_uuid(),
    agent_id text not null,
    payment_id text unique references "Axelera-Trading-Plus".payments(_id),
    amount numeric(18,2) not null,
    date date not null,
    created_at timestamptz not null default now()
);
create index cash_ledger_agent_idx on "Axelera-Trading-Plus".agent_cash_ledger(agent_id,date);
create table "Axelera-Trading-Plus".customer_favorites (
    user_id text not null references "Axelera-Trading-Plus".users(_id),
    customer_id text not null references "Axelera-Trading-Plus".customers(_id),
    primary key(user_id,customer_id)
);
create index favorites_customer_idx on "Axelera-Trading-Plus".customer_favorites(customer_id);
create table "Axelera-Trading-Plus".customer_changes (
    id uuid primary key default gen_random_uuid(),
    customer_id text not null references "Axelera-Trading-Plus".customers(_id),
    actor_id text not null,
    changes jsonb not null,
    created_at timestamptz not null default now()
);
create index customer_changes_customer_idx on "Axelera-Trading-Plus".customer_changes(customer_id,created_at desc);
create table "Axelera-Trading-Plus".packages (
    _id text primary key default substr(replace(gen_random_uuid()::text,'-',''),1,24),
    purchase_id text not null unique references "Axelera-Trading-Plus".customer_purchases(_id),
    customer_id text not null references "Axelera-Trading-Plus".customers(_id),
    product_index integer not null,
    agent_id text not null,
    manager_id text,
    branch text,
    status text not null default 'pending' check(status in ('pending','packaging','delivering','delivered')),
    location_id text references "Axelera-Trading-Plus".inventory_locations(_id),
    metadata jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);
create index packages_customer_idx on "Axelera-Trading-Plus".packages(customer_id);
create index packages_agent_idx on "Axelera-Trading-Plus".packages(agent_id,status);
create index packages_location_idx on "Axelera-Trading-Plus".packages(location_id);
create table "Axelera-Trading-Plus".inventory_movements (
    id uuid primary key default gen_random_uuid(),
    product_id text not null references "Axelera-Trading-Plus".products(_id),
    location_id text not null references "Axelera-Trading-Plus".inventory_locations(_id),
    actor_id text not null,
    quantity_change numeric(18,4) not null,
    reason text not null,
    request_key text not null unique,
    package_id text references "Axelera-Trading-Plus".packages(_id),
    created_at timestamptz not null default now()
);
create index movements_product_idx on "Axelera-Trading-Plus".inventory_movements(product_id,created_at desc);
create index movements_location_idx on "Axelera-Trading-Plus".inventory_movements(location_id);
create index movements_package_idx on "Axelera-Trading-Plus".inventory_movements(package_id);
create table "Axelera-Trading-Plus".workflow_requests (
    actor_id text not null,
    request_key text not null,
    operation text not null,
    payload jsonb not null,
    result jsonb not null,
    created_at timestamptz not null default now(),
    primary key(actor_id,request_key)
);

-- Central backend-only authorization shared by read and write RPCs.
create function "Axelera-Trading-Plus".workflow_actor(p_actor text)
returns "Axelera-Trading-Plus".users language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users;
begin
    select * into u from "Axelera-Trading-Plus".users where _id=p_actor;
    if not found or not u.is_active or u.account_locked or u.login_blocked
       or lower(u.status) in ('inactive','disabled','not active','under review') then
        raise exception using errcode='42501', message='Account is not active';
    end if;
    return u;
end; $$;
create function "Axelera-Trading-Plus".can_access_customer(p_actor text,p_customer text)
returns boolean language sql stable security invoker set search_path='' as $$
select exists(select 1 from "Axelera-Trading-Plus".users u join "Axelera-Trading-Plus".customers c on c._id=p_customer
where u._id=p_actor and (u.role in ('executive','admin') or c.agent_id=u._id or (u.role='manager' and c.manager_id=u._id)));
$$;

create function public.agent_mutation(p_actor text,p_operation text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
 u "Axelera-Trading-Plus".users;
 c "Axelera-Trading-Plus".customers;
 pr "Axelera-Trading-Plus".products;
 purchase "Axelera-Trading-Plus".customer_purchases;
 paid numeric; amount numeric; idx integer; months integer; result jsonb; prior record;
 key_id text := substr(replace(gen_random_uuid()::text,'-',''),1,24);
 today date := (now() at time zone 'Africa/Accra')::date;
begin
 u := "Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('agent','manager','executive','admin') then raise exception using errcode='42501',message='Agent access required'; end if;
 if length(coalesce(p_request_key,'')) not between 8 and 200 then raise exception 'A request key is required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_actor||':'||p_request_key,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
   if prior.operation<>p_operation or prior.payload<>p_data then raise exception using errcode='23505',message='Request key was already used for different data'; end if;
   return prior.result;
 end if;
 if p_operation='customer_create' then
   if u.role not in ('agent','manager') then raise exception using errcode='42501',message='Agent or manager required'; end if;
   if nullif(trim(p_data->>'name'),'') is null or nullif(trim(p_data->>'phone_number'),'') is null then raise exception 'Name and phone are required'; end if;
   if u.role='agent' and u.manager_id is null then raise exception 'Agent is not linked to a manager'; end if;
   insert into "Axelera-Trading-Plus".customers(_id,name,phone_number,location,occupation,comment,image_url,coordinates,agent_id,manager_id,lead_registered_at)
   values(key_id,trim(p_data->>'name'),trim(p_data->>'phone_number'),p_data->>'location',p_data->>'occupation',p_data->>'comment',p_data->>'image_url',p_data->'coordinates',
       case when u.role='agent' then u._id else null end,case when u.role='manager' then u._id else u.manager_id end,now());
   result:=jsonb_build_object('ok',true,'customer_id',key_id,'customer_name',p_data->>'name','message','Customer registered successfully!');
 else
   select * into c from "Axelera-Trading-Plus".customers where _id=p_data->>'customer_id' for update;
   if not found or not "Axelera-Trading-Plus".can_access_customer(p_actor,c._id) then raise exception using errcode='42501',message='Customer not found or not accessible'; end if;
   if p_operation='customer_update' then
     insert into "Axelera-Trading-Plus".customer_changes(customer_id,actor_id,changes) values(c._id,p_actor,p_data-'customer_id');
     update "Axelera-Trading-Plus".customers set
       name=coalesce(nullif(trim(p_data->>'name'),''),name), phone_number=coalesce(p_data->>'phone_number',phone_number),
       location=coalesce(p_data->>'location',location),occupation=coalesce(p_data->>'occupation',occupation),
       comment=coalesce(p_data->>'comment',comment),image_url=coalesce(p_data->>'image_url',image_url),
       coordinates=coalesce(p_data->'coordinates',coordinates),updated_at=now() where _id=c._id;
     result:=jsonb_build_object('ok',true,'message','Customer updated');
   elsif p_operation='favorite' then
     delete from "Axelera-Trading-Plus".customer_favorites where user_id=p_actor and customer_id=c._id;
     if found then result:=jsonb_build_object('ok',true,'is_favorite',false);
     else insert into "Axelera-Trading-Plus".customer_favorites values(p_actor,c._id); result:=jsonb_build_object('ok',true,'is_favorite',true); end if;
   elsif p_operation='purchase_create' then
     if u.role<>'agent' then raise exception using errcode='42501',message='Agent required'; end if;
     select * into pr from "Axelera-Trading-Plus".products where _id=p_data->>'product_id' and active;
     if not found or (pr.manager_id is not null and pr.manager_id is distinct from c.manager_id) then raise exception 'Product is not available for this customer'; end if;
     months:=coalesce((p_data->>'end_term_months')::integer,6);
     if months<1 or months>36 then raise exception 'Term must be between 1 and 36 months'; end if;
     select coalesce(max(product_index)+1,0) into idx from "Axelera-Trading-Plus".customer_purchases where customer_id=c._id;
     insert into "Axelera-Trading-Plus".customer_purchases(_id,customer_id,product_id,product_name,purchase_date,quantity,unit_price,product_index,end_date,agent_id,manager_id)
     values(key_id,c._id,pr._id,pr.name,today,1,pr.installment_price,idx,(today+make_interval(months=>months))::date,c.agent_id,c.manager_id);
     result:=jsonb_build_object('ok',true,'purchase_id',key_id,'customer_id',c._id,'customer_name',c.name,'product_index',idx,'message','Product assigned successfully');
   elsif p_operation in ('payment_create','package_submit') then
     if p_data->>'payment_type'='SUSU' and p_operation='payment_create' then
       purchase:=null;
     else
       select * into purchase from "Axelera-Trading-Plus".customer_purchases where customer_id=c._id and product_index=(p_data->>'product_index')::integer for update;
       if not found then raise exception 'Purchase not found'; end if;
       if purchase.status in ('closed','cancelled') then raise exception 'This purchase is closed'; end if;
     end if;
     select coalesce(sum(case when payment_type='WITHDRAWAL' then -amount else amount end),0) into paid from "Axelera-Trading-Plus".payments
       where customer_id=c._id and voided_at is null and (case when purchase._id is null then payment_type='SUSU' else purchase_id=purchase._id end);
     if p_operation='payment_create' then
       if coalesce(p_data->>'method','Cash')<>'Cash' then raise exception 'Use verified provider payment processing for non-cash payments'; end if;
       amount:=(p_data->>'amount')::numeric;
       if amount is null or amount<=0 or amount<>round(amount,2) or amount>9999999999999999 then raise exception 'Invalid payment amount'; end if;
       if purchase._id is not null and amount+paid>purchase.total_price then raise exception 'Payment exceeds the remaining balance'; end if;
       insert into "Axelera-Trading-Plus".payments(_id,customer_id,agent_id,manager_id,date,payment_type,amount,purchase_id,product_index,product_name,recorded_by_agent_id,idempotency_key,note)
       values(key_id,c._id,c.agent_id,c.manager_id,today,case when purchase._id is null then 'SUSU' else 'PRODUCT' end,amount,purchase._id,purchase.product_index,purchase.product_name,p_actor,p_actor||':'||p_request_key,coalesce(p_data->>'note',''));
       insert into "Axelera-Trading-Plus".agent_cash_ledger(agent_id,payment_id,amount,date) values(p_actor,key_id,amount,today);
       update "Axelera-Trading-Plus".customers set lead_stage='customer',lead_converted_at=coalesce(lead_converted_at,now()),archived=false where _id=c._id;
       if purchase._id is not null and amount+paid>=purchase.total_price then update "Axelera-Trading-Plus".customer_purchases set status='completed' where _id=purchase._id; end if;
       result:=jsonb_build_object('ok',true,'message','Payment recorded','payment_id',key_id,'amount',amount,'customer_id',c._id,'customer_name',c.name,'total_paid',paid+amount,'amount_left',greatest(0,coalesce(purchase.total_price,0)-paid-amount));
     else
       if paid<purchase.total_price then raise exception 'Full payment is required before packaging'; end if;
       insert into "Axelera-Trading-Plus".packages(purchase_id,customer_id,product_index,agent_id,manager_id,branch)
       values(purchase._id,c._id,purchase.product_index,c.agent_id,c.manager_id,u.branch)
       on conflict(purchase_id) do nothing;
       result:=jsonb_build_object('ok',true,'message','Submitted for packaging');
     end if;
   else raise exception 'Unsupported agent operation'; end if;
 end if;
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,p_operation,p_data,result,now());
 insert into "Axelera-Trading-Plus".activity_logs(user_id,action,details) values(p_actor,p_operation,jsonb_build_object('customer_id',coalesce(c._id,key_id),'request_key',p_request_key));
 return result;
end; $$;

-- Service-only API views used by bounded, ownership-filtered backend reads.
create view public.customers with(security_invoker=true) as select * from "Axelera-Trading-Plus".customers;
create view public.customer_purchases with(security_invoker=true) as select * from "Axelera-Trading-Plus".customer_purchases;
create view public.payments with(security_invoker=true) as select * from "Axelera-Trading-Plus".payments;
create view public.products with(security_invoker=true) as select * from "Axelera-Trading-Plus".products;
create view public.inventory_locations with(security_invoker=true) as select * from "Axelera-Trading-Plus".inventory_locations;
create view public.inventory_balances with(security_invoker=true) as select * from "Axelera-Trading-Plus".inventory_balances;
create view public.inventory_movements with(security_invoker=true) as select * from "Axelera-Trading-Plus".inventory_movements;
create view public.agent_cash_ledger with(security_invoker=true) as select * from "Axelera-Trading-Plus".agent_cash_ledger;
create view public.customer_favorites with(security_invoker=true) as select * from "Axelera-Trading-Plus".customer_favorites;
create view public.customer_changes with(security_invoker=true) as select * from "Axelera-Trading-Plus".customer_changes;
create view public.packages with(security_invoker=true) as select * from "Axelera-Trading-Plus".packages;
create or replace view public.users with(security_invoker=true) as select * from "Axelera-Trading-Plus".users;

create function public.agent_workspace(p_actor text,p_customer text default null,p_page integer default 1,p_search text default '',p_date date default null,p_status text default 'all',p_stage text default 'all')
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('agent','manager','executive','admin') then raise exception using errcode='42501',message='Agent access required'; end if;
 if p_page<1 or p_page>100000 or length(p_search)>200 then raise exception 'Invalid listing parameters'; end if;
 if p_customer is not null and not "Axelera-Trading-Plus".can_access_customer(p_actor,p_customer) then raise exception using errcode='42501',message='Customer not found'; end if;
 with visible as (
   select c.* from "Axelera-Trading-Plus".customers c where
   (c.agent_id=p_actor or (u.role='manager' and c.manager_id=p_actor) or u.role in ('executive','admin')) and not c.archived
 ), customer_totals as (
   select c._id,coalesce(sum(case when p.payment_type='WITHDRAWAL' then -p.amount else p.amount end) filter(where p.payment_type<>'SUSU'),0) as total_paid,
          max(p.date) as last_payment_date,
          coalesce(sum(p.amount) filter(where p.payment_type<>'WITHDRAWAL' and p.date=(now() at time zone 'Africa/Accra')::date),0) as today_paid
   from visible c left join "Axelera-Trading-Plus".payments p on p.customer_id=c._id and p.voided_at is null group by c._id
 ), enriched as (
   select c.*,t.total_paid,t.last_payment_date,t.today_paid,
     exists(select 1 from "Axelera-Trading-Plus".customer_favorites f where f.user_id=p_actor and f.customer_id=c._id) as is_favorite
   from visible c join customer_totals t using(_id)
 ), filtered as (
   select * from enriched where
   (p_stage='all' or lead_stage=p_stage) and (p_status='all' or (p_status='favorites' and is_favorite) or (p_status='active' and last_payment_date>=current_date-30) or (p_status='not_active' and (last_payment_date<current_date-30 or last_payment_date is null)))
   and (p_customer is null or _id=p_customer)
   and (p_search='' or name ilike '%'||replace(replace(replace(p_search,'\','\\'),'%','\%'),'_','\_')||'%' escape '\'
        or phone_number ilike '%'||replace(replace(replace(p_search,'\','\\'),'%','\%'),'_','\_')||'%' escape '\')
 ), page as (
   select * from filtered order by date_registered desc,_id offset (p_page-1)*30 limit 30
 ), purchases as (
   select p.*,coalesce((select sum(case when pay.payment_type='WITHDRAWAL' then -pay.amount else pay.amount end)
     from "Axelera-Trading-Plus".payments pay where pay.purchase_id=p._id and pay.voided_at is null),0) as amount_paid
   from "Axelera-Trading-Plus".customer_purchases p where p.customer_id in(select _id from page)
 ), visible_payments as (
   select p.*,c.name as customer_name from "Axelera-Trading-Plus".payments p join visible c on c._id=p.customer_id
   where p.voided_at is null and (p_customer is null or c._id=p_customer) and (p_date is null or p.date=p_date)
 ), totals as (
   select coalesce(sum(amount) filter(where payment_type<>'WITHDRAWAL'),0) as total_paid,
          coalesce(sum(amount) filter(where date=(now() at time zone 'Africa/Accra')::date and payment_type<>'WITHDRAWAL'),0) as today_collections
   from visible_payments
 )
 select jsonb_build_object(
   'customers',coalesce((select jsonb_agg(to_jsonb(c) order by date_registered desc,_id) from page c),'[]'::jsonb),
   'total_customers',(select count(*) from filtered),
   'stats',jsonb_build_object('total_customers',(select count(*) from visible),
     'active_count',(select count(*) from enriched where last_payment_date>=current_date-30),
     'not_active_count',(select count(*) from enriched where last_payment_date<current_date-30 or last_payment_date is null),
     'favorites_count',(select count(*) from enriched where is_favorite),
     'attends_today_count',(select count(*) from enriched where today_paid>0),
     'total_collected_today',(select coalesce(sum(today_paid),0) from enriched)),
   'purchases',coalesce((select jsonb_agg(to_jsonb(p) order by product_index) from purchases p),'[]'::jsonb),
   'payments',coalesce((select jsonb_agg(to_jsonb(p)) from (select * from visible_payments order by created_at desc,_id limit 300) p),'[]'::jsonb),
   'total_collected_today',(select today_collections from totals),
   'favorites',coalesce((select jsonb_agg(customer_id) from "Axelera-Trading-Plus".customer_favorites where user_id=p_actor),'[]'::jsonb),
   'products',coalesce((select jsonb_agg(to_jsonb(p)) from (select * from "Axelera-Trading-Plus".products where active and (manager_id is null or manager_id=coalesce(u.manager_id,u._id) or u.role in ('executive','admin')) order by name,_id limit 1000) p),'[]'::jsonb),
   'account_money_total',coalesce((select sum(amount) from "Axelera-Trading-Plus".agent_cash_ledger where agent_id=p_actor),0),
   'packages',coalesce((select jsonb_agg(to_jsonb(p)) from (select * from "Axelera-Trading-Plus".packages where customer_id in(select _id from visible) and (p_customer is null or customer_id=p_customer) order by created_at desc limit 300) p),'[]'::jsonb)
 ) into result;
 return result;
end; $$;

do $$ declare t text; begin
foreach t in array array['products','inventory_locations','inventory_balances','inventory_movements','agent_cash_ledger','customer_favorites','customer_changes','packages','workflow_requests'] loop
 execute format('alter table %I.%I enable row level security','Axelera-Trading-Plus',t);
 execute format('revoke all on %I.%I from public,anon,authenticated','Axelera-Trading-Plus',t);
 execute format('grant select,insert,update,delete on %I.%I to service_role','Axelera-Trading-Plus',t);
end loop;
foreach t in array array['customers','customer_purchases','payments','products','inventory_locations','inventory_balances','inventory_movements','agent_cash_ledger','customer_favorites','customer_changes','packages'] loop
 execute format('revoke all on public.%I from public,anon,authenticated',t);
 execute format('grant select,insert,update,delete on public.%I to service_role',t);
end loop;
end $$;
revoke all on function "Axelera-Trading-Plus".workflow_actor(text),"Axelera-Trading-Plus".can_access_customer(text,text),public.agent_mutation(text,text,text,jsonb),public.agent_workspace(text,text,integer,text,date,text,text) from public,anon,authenticated;
grant execute on function "Axelera-Trading-Plus".workflow_actor(text),"Axelera-Trading-Plus".can_access_customer(text,text),public.agent_mutation(text,text,text,jsonb),public.agent_workspace(text,text,integer,text,date,text,text) to service_role;
notify pgrst,'reload schema';
