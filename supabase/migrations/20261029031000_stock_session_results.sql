create or replace function public.inventory_mutation(p_actor text,p_operation text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
 u "Axelera-Trading-Plus".users;
 pr "Axelera-Trading-Plus".products;
 loc "Axelera-Trading-Plus".inventory_locations;
 pack "Axelera-Trading-Plus".packages;
 purchase "Axelera-Trading-Plus".customer_purchases;
 qty numeric; old_qty numeric; result jsonb; prior record; item jsonb;
 key_id text:=substr(replace(gen_random_uuid()::text,'-',''),1,24);
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('inventory','executive','admin') then raise exception using errcode='42501',message='Inventory access required'; end if;
 if u.role='inventory' and (u.settings#>>'{inventory,can_write}') is distinct from 'true' then
    raise exception using errcode='42501',message='Inventory write permission has not been assigned'; end if;
 if length(coalesce(p_request_key,'')) not between 8 and 200 then raise exception 'Request key is required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_actor||':'||p_request_key,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
   if prior.operation<>p_operation or prior.payload<>p_data then raise exception using errcode='23505',message='Request key reused with different data'; end if;
   return prior.result;
 end if;
 if p_operation='location_create' then
   if u.role='inventory' and p_data->>'branch' is distinct from u.branch then raise exception using errcode='42501',message='Branch access denied'; end if;
   insert into "Axelera-Trading-Plus".inventory_locations(_id,branch,name,code)
   values(key_id,p_data->>'branch',p_data->>'name',p_data->>'code');
   result:=jsonb_build_object('ok',true,'id',key_id);
 elsif p_operation in ('product_create','product_update','product_delete') then
   if p_operation='product_create' then
     insert into "Axelera-Trading-Plus".products(_id,name,category,brand,sku,description,image_url,cash_price,installment_price,wholesale_price,reorder_point)
     values(key_id,trim(p_data->>'name'),coalesce(p_data->>'category','Others'),coalesce(p_data->>'brand',''),coalesce(nullif(p_data->>'sku',''),'AX-'||upper(key_id)),coalesce(p_data->>'description',''),p_data->>'image_url',coalesce((p_data->>'cash_price')::numeric,0),coalesce((p_data->>'installment_price')::numeric,0),coalesce((p_data->>'wholesale_price')::numeric,0),coalesce((p_data->>'reorder_point')::int,10));
     qty:=coalesce((p_data->>'quantity')::numeric,0);
     if qty<0 or qty='NaN'::numeric then raise exception 'Invalid initial stock quantity'; end if;
     for item in select value from jsonb_array_elements(coalesce(p_data->'stock_assignments','[]'::jsonb)) order by value->>'locationId' loop
       select * into loc from "Axelera-Trading-Plus".inventory_locations where _id=item->>'locationId' and active;
       if not found or loc.branch is distinct from item->>'branch' then raise exception 'Invalid stock assignment location'; end if;
       if u.role='inventory' and loc.branch is distinct from u.branch then raise exception using errcode='42501',message='Branch access denied'; end if;
       insert into "Axelera-Trading-Plus".inventory_balances(product_id,location_id,quantity,unit_cost)
         values(key_id,loc._id,qty,coalesce((p_data->>'unit_cost')::numeric,0));
       insert into "Axelera-Trading-Plus".inventory_movements(product_id,location_id,actor_id,quantity_change,reason,request_key)
         values(key_id,loc._id,p_actor,qty,'initial stock',p_actor||':'||p_request_key||':'||loc._id);
     end loop;
   else
     select * into pr from "Axelera-Trading-Plus".products where _id=p_data->>'product_id' for update;
     if not found then raise exception 'Product not found'; end if;
     if u.role='inventory' then raise exception using errcode='42501',message='Global catalog edits require an administrator or executive'; end if;
     key_id:=pr._id;
     update "Axelera-Trading-Plus".products set
       name=coalesce(nullif(trim(p_data->>'name'),''),name),category=coalesce(p_data->>'category',category),brand=coalesce(p_data->>'brand',brand),
       description=coalesce(p_data->>'description',description),image_url=coalesce(p_data->>'image_url',image_url),
       cash_price=coalesce((p_data->>'cash_price')::numeric,cash_price),installment_price=coalesce((p_data->>'installment_price')::numeric,installment_price),
       wholesale_price=coalesce((p_data->>'wholesale_price')::numeric,wholesale_price),reorder_point=coalesce((p_data->>'reorder_point')::int,reorder_point),
       active=case when p_operation='product_delete' then false else active end,updated_at=now() where _id=pr._id;
   end if;
   result:=jsonb_build_object('ok',true,'id',key_id);
 elsif p_operation='stock_adjust' then
   select * into loc from "Axelera-Trading-Plus".inventory_locations where _id=p_data->>'location_id' and active;
   if not found then raise exception 'Location not found'; end if;
   if u.role='inventory' and loc.branch is distinct from u.branch then raise exception using errcode='42501',message='Branch access denied'; end if;
   if jsonb_array_length(p_data->'lines')<1 or jsonb_array_length(p_data->'lines')>200 then raise exception 'Provide 1 to 200 stock lines'; end if;
   result:=jsonb_build_object('updates','[]'::jsonb);
   -- All requests lock products/balances in a stable order.
   for item in select value from jsonb_array_elements(p_data->'lines') order by value->>'product_id' loop
     select * into pr from "Axelera-Trading-Plus".products where _id=item->>'product_id' and active for update;
     if not found then raise exception 'Product not found'; end if;
     qty:=(item->>'quantity_change')::numeric;
     if qty is null or qty=0 or qty='NaN'::numeric then raise exception 'Nonzero finite quantity required'; end if;
     if nullif(trim(p_data->>'reason'),'') is null then raise exception 'Stock adjustment reason is required'; end if;
     insert into "Axelera-Trading-Plus".inventory_balances(product_id,location_id) values(pr._id,loc._id) on conflict do nothing;
     select quantity into old_qty from "Axelera-Trading-Plus".inventory_balances where product_id=pr._id and location_id=loc._id for update;
     update "Axelera-Trading-Plus".inventory_balances set quantity=quantity+qty,unit_cost=coalesce((item->>'unit_cost')::numeric,unit_cost),updated_at=now() where product_id=pr._id and location_id=loc._id;
     insert into "Axelera-Trading-Plus".inventory_movements(product_id,location_id,actor_id,quantity_change,reason,request_key)
     values(pr._id,loc._id,p_actor,qty,p_data->>'reason',p_actor||':'||p_request_key||':'||pr._id);
     result:=jsonb_set(result,'{updates}',(result->'updates')||jsonb_build_array(jsonb_build_object('productId',pr._id,'productName',pr.name,'sku',pr.sku,'category',pr.category,'brand',pr.brand,'previousQuantity',old_qty,'quantityChanged',abs(qty),'newQuantity',old_qty+qty,'updateType',case when qty<0 then 'subtract' else 'add' end)));
   end loop;
   result:=jsonb_build_object('ok',true,'message','Stock updated','session',jsonb_build_object('id',p_request_key,'branch',loc.branch,'locationId',loc._id,'locationName',loc.name,'reason',p_data->>'reason','createdAt',now(),'updates',result->'updates','totalUpdates',jsonb_array_length(result->'updates')));
 elsif p_operation='package_transition' then
   select * into pack from "Axelera-Trading-Plus".packages where _id=p_data->>'package_id' for update;
   if not found then raise exception 'Package not found'; end if;
   if u.role='inventory' and pack.branch is distinct from u.branch then raise exception using errcode='42501',message='Branch access denied'; end if;
   select * into purchase from "Axelera-Trading-Plus".customer_purchases where _id=pack.purchase_id for update;
   if pack.status=p_data->>'status' then result:=jsonb_build_object('ok',true,'message','Status already applied');
   elsif pack.status='pending' and p_data->>'status'='packaging' then
     select * into loc from "Axelera-Trading-Plus".inventory_locations where _id=p_data->>'location_id' and active;
     if not found or loc.branch is distinct from pack.branch then raise exception 'Choose a stock location in the package branch'; end if;
     update "Axelera-Trading-Plus".inventory_balances set reserved=reserved+purchase.quantity,updated_at=now()
       where product_id=purchase.product_id and location_id=loc._id and quantity-reserved>=purchase.quantity;
     if not found then raise exception 'Insufficient unreserved stock'; end if;
     update "Axelera-Trading-Plus".packages set status='packaging',location_id=loc._id,updated_at=now() where _id=pack._id;
     result:=jsonb_build_object('ok',true,'message','Stock reserved for packaging');
   elsif pack.status='packaging' and p_data->>'status'='delivering' then
     update "Axelera-Trading-Plus".inventory_balances set reserved=reserved-purchase.quantity,quantity=quantity-purchase.quantity,updated_at=now()
       where product_id=purchase.product_id and location_id=pack.location_id and reserved>=purchase.quantity;
     if not found then raise exception 'Stock reservation not found'; end if;
     insert into "Axelera-Trading-Plus".inventory_movements(product_id,location_id,actor_id,quantity_change,reason,request_key,package_id)
     values(purchase.product_id,pack.location_id,p_actor,-purchase.quantity,'dispatch',p_actor||':'||p_request_key,pack._id);
     update "Axelera-Trading-Plus".packages set status='delivering',updated_at=now() where _id=pack._id;
     result:=jsonb_build_object('ok',true,'message','Stock dispatched');
   else raise exception 'Invalid package status transition'; end if;
 else raise exception 'Unsupported inventory operation'; end if;
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,p_operation,p_data,result,now());
 insert into "Axelera-Trading-Plus".activity_logs(user_id,action,details) values(p_actor,p_operation,jsonb_build_object('request_key',p_request_key,'result',result));
 return result;
end; $$;
revoke all on function public.inventory_mutation(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.inventory_mutation(text,text,text,jsonb) to service_role;
notify pgrst,'reload schema';
