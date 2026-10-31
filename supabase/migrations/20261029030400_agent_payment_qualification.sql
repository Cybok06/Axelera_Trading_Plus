create or replace function public.agent_mutation(p_actor text,p_operation text,p_request_key text,p_data jsonb)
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
     select coalesce(sum(case when pay.payment_type='WITHDRAWAL' then -pay.amount else pay.amount end),0) into paid from "Axelera-Trading-Plus".payments pay
       where pay.customer_id=c._id and pay.voided_at is null and (case when purchase._id is null then pay.payment_type='SUSU' else pay.purchase_id=purchase._id end);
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