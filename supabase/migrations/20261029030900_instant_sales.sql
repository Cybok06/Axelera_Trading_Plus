create function public.agent_instant_sale(p_actor text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users;pr "Axelera-Trading-Plus".products; prior record; result jsonb;
 customer text:=substr(replace(gen_random_uuid()::text,'-',''),1,24);
 purchase text:=substr(replace(gen_random_uuid()::text,'-',''),1,24);
 payment text:=substr(replace(gen_random_uuid()::text,'-',''),1,24);
 today date:=(now() at time zone 'Africa/Accra')::date;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('agent','manager') then raise exception using errcode='42501',message='Agent or manager required'; end if;
 if u.role='agent' and u.manager_id is null then raise exception 'Agent is not linked to a manager'; end if;
 if length(coalesce(p_request_key,'')) not between 8 and 200 then raise exception 'Request key required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_actor||':'||p_request_key,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
   if prior.operation<>'instant_sale' or prior.payload<>p_data then raise exception using errcode='23505',message='Request key reused with different data'; end if;
   return prior.result;
 end if;
 if nullif(trim(p_data->>'name'),'') is null or nullif(trim(p_data->>'phone_number'),'') is null then raise exception 'Customer name and phone are required'; end if;
 if p_data->>'method' is distinct from 'Cash' then raise exception 'Only verified cash sales can be recorded here'; end if;
 select * into pr from "Axelera-Trading-Plus".products where _id=p_data->>'product_id' and active;
 if not found or pr.cash_price<=0 or (pr.manager_id is not null and pr.manager_id is distinct from case when u.role='manager' then u._id else u.manager_id end) then raise exception 'Product not available'; end if;
 insert into "Axelera-Trading-Plus".customers(_id,name,phone_number,location,agent_id,manager_id,lead_stage,lead_registered_at,lead_converted_at)
 values(customer,p_data->>'name',p_data->>'phone_number',p_data->>'location',case when u.role='agent' then u._id else null end,case when u.role='manager' then u._id else u.manager_id end,'customer',now(),now());
 insert into "Axelera-Trading-Plus".customer_purchases(_id,customer_id,product_id,product_name,purchase_date,quantity,unit_price,product_index,purchase_type,status,agent_id,manager_id)
 values(purchase,customer,pr._id,pr.name,today,1,pr.cash_price,0,'Instant Sale','completed',case when u.role='agent' then u._id else null end,case when u.role='manager' then u._id else u.manager_id end);
 insert into "Axelera-Trading-Plus".payments(_id,customer_id,agent_id,manager_id,date,payment_type,amount,purchase_id,product_index,product_name,method,recorded_by_agent_id,idempotency_key)
 values(payment,customer,case when u.role='agent' then u._id else null end,case when u.role='manager' then u._id else u.manager_id end,today,'PRODUCT',pr.cash_price,purchase,0,pr.name,'Cash',u._id,p_actor||':'||p_request_key);
 insert into "Axelera-Trading-Plus".agent_cash_ledger(agent_id,payment_id,amount,date) values(u._id,payment,pr.cash_price,today);
 insert into "Axelera-Trading-Plus".activity_logs(user_id,action,details) values(u._id,'instant_sale',jsonb_build_object('purchase_id',purchase,'payment_id',payment));
 result:=jsonb_build_object('ok',true,'sale_id',purchase,'payment_id',payment,'customer_id',customer,'customer_name',p_data->>'name','product_index',0,'message','Instant sale recorded. Submit the paid item for packaging.');
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,'instant_sale',p_data,result,now());
 return result;
end; $$;
revoke all on function public.agent_instant_sale(text,text,jsonb) from public,anon,authenticated;
grant execute on function public.agent_instant_sale(text,text,jsonb) to service_role;
notify pgrst,'reload schema';
