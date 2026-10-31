create or replace function public.undelivered_mutation(p_actor text,p_operation text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; manager "Axelera-Trading-Plus".users;
 prior "Axelera-Trading-Plus".workflow_requests; item "Axelera-Trading-Plus".undelivered_items;
 purchase "Axelera-Trading-Plus".customer_purchases; customer "Axelera-Trading-Plus".customers;
 product "Axelera-Trading-Plus".products; line jsonb; record_id uuid; result jsonb; next_status text;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('agent','manager','inventory','admin','executive') then raise exception using errcode='42501',message='Access denied'; end if;
 if p_request_key is null or length(p_request_key) not between 8 and 200 then raise exception 'Request key required'; end if;
 perform pg_advisory_xact_lock(hashtextextended('undelivered-request:'||p_actor||':'||p_request_key,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
  if prior.operation<>'undelivered:'||p_operation or (prior.payload-'evidence_url')<>(p_data-'evidence_url') then raise exception using errcode='23505',message='Request key reused'; end if;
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
  next_status:='pending';
 else
  record_id:=(p_data->>'id')::uuid;
  if not "Axelera-Trading-Plus".can_access_undelivered(p_actor,record_id) then raise exception using errcode='42501',message='Record not accessible'; end if;
  select * into item from "Axelera-Trading-Plus".undelivered_items where _id=record_id for update;
  if item.status='delivered' then
   if p_operation='status' and p_data->>'status'='delivered' then return jsonb_build_object('ok',true,'message','Already delivered.'); end if;
   raise exception 'Delivered records cannot be changed';
  end if;
  if p_data ? 'version' and (p_data->>'version')::integer<>item.version then raise exception using errcode='23505',message='Record changed. Refresh before updating'; end if;
  next_status:=item.status;
  if p_operation='send' then
   if u.role<>'manager' then raise exception using errcode='42501',message='Manager required'; end if;
   update "Axelera-Trading-Plus".undelivered_items set inventory_sent_at=coalesce(inventory_sent_at,now()) where _id=record_id;
  elsif p_operation='inventory_update' then
   if u.role not in ('inventory','executive','admin') or item.inventory_sent_at is null then raise exception using errcode='42501',message='Inventory queue required'; end if;
   next_status:=p_data->>'status';
   if next_status not in ('pending','preparing','products_in') or length(trim(coalesce(p_data->>'reason',''))) not between 1 and 2000 then raise exception 'A valid status and reason are required'; end if;
   update "Axelera-Trading-Plus".undelivered_items set inventory_reason=trim(p_data->>'reason'),inventory_updated_at=now(),inventory_updated_by=p_actor,inventory_updated_by_name=u.name where _id=record_id;
  elsif p_operation='status' then
   if u.role='inventory' then raise exception using errcode='42501',message='Use inventory update'; end if;
   next_status:=p_data->>'status';
   if next_status='delivered' then
    if u.role='agent' and not exists(select 1 from "Axelera-Trading-Plus".uploaded_images where actor_id=p_actor and url=p_data->>'evidence_url') then raise exception 'An uploaded delivery photo is required'; end if;
    update "Axelera-Trading-Plus".undelivered_items set delivered_at=now(),delivery_evidence=jsonb_build_object('image_url',p_data->>'evidence_url','actor_id',p_actor,'captured_at',now()) where _id=record_id;
   end if;
  else raise exception 'Unsupported missing-product operation'; end if;
 end if;
 if next_status is null or next_status not in ('pending','preparing','products_in','delivered') then raise exception 'Invalid status'; end if;
 update "Axelera-Trading-Plus".undelivered_items set status=next_status,version=version+1,updated_at=now(),history=history||jsonb_build_array(jsonb_build_object('event',p_operation,'status',next_status,'at',now(),'by',p_actor,'name',u.name,'role',u.role,'reason',p_data->>'reason')) where _id=record_id;
 result:=jsonb_build_object('ok',true,'message','Missing products saved.','id',record_id);
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,'undelivered:'||p_operation,p_data,result,now());
 return result;
end; $$;

revoke all on function public.undelivered_mutation(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.undelivered_mutation(text,text,text,jsonb) to service_role;
notify pgrst,'reload schema';
