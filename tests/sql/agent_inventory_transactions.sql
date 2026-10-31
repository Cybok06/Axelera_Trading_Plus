-- Run with a privileged test connection. All fixtures are rolled back.
begin;
do $test$
declare
 actor text:='__sqltest_agent'; other_agent text:='__sqltest_other'; inventory text:='687b9959802464f783c5d4b6';
 customer text; product text; location text; purchase text; package text; response jsonb; again jsonb; snapshot jsonb; balance numeric;
 hash text:='$2b$12$YqCs6KIRx9qAP3Ks/iJsguXO8z2MD7wU.XZTHqJ45t66rJ1G2L.f6';
begin
 insert into "Axelera-Trading-Plus".users(_id,username,password,role,name,branch,manager_id,account_group_id)
 values(actor,'__sqltest_agent',hash,'agent','Test Agent','Accra',inventory,actor),
       (other_agent,'__sqltest_other',hash,'agent','Other Agent','Accra',inventory,other_agent);
 response:=public.inventory_mutation(inventory,'location_create','__sqltest_location','{"branch":"Accra","name":"Test Location","code":"__sqltest_location"}');
 location:=response->>'id';
 response:=public.inventory_mutation(inventory,'product_create','__sqltest_product',jsonb_build_object('name','Test product','cash_price',100,'installment_price',100,'quantity',2,'stock_assignments',jsonb_build_array(jsonb_build_object('branch','Accra','locationId',location))));
 product:=response->>'id';
 response:=public.agent_mutation(actor,'customer_create','__sqltest_customer','{"name":"Test Customer","phone_number":"0200000000"}');
 customer:=response->>'customer_id';
 again:=public.agent_mutation(actor,'customer_create','__sqltest_customer','{"name":"Test Customer","phone_number":"0200000000"}');
 if response<>again then raise exception 'Customer retry changed result'; end if;
 begin
   perform public.agent_mutation(actor,'customer_create','__sqltest_customer','{"name":"Different","phone_number":"0200000000"}');
   raise exception 'Mismatched request key was accepted';
 exception when unique_violation then null; end;
 begin
   perform public.agent_mutation(other_agent,'customer_update','__sqltest_cross_owner',jsonb_build_object('customer_id',customer,'name','Unauthorized'));
   raise exception 'Cross-agent mutation was accepted';
 exception when insufficient_privilege then null; end;
 response:=public.agent_mutation(actor,'purchase_create','__sqltest_purchase',jsonb_build_object('customer_id',customer,'product_id',product));
 purchase:=response->>'purchase_id';
 response:=public.agent_mutation(actor,'payment_create','__sqltest_payment1',jsonb_build_object('customer_id',customer,'product_index',0,'amount','60.10','method','Cash'));
 again:=public.agent_mutation(actor,'payment_create','__sqltest_payment1',jsonb_build_object('customer_id',customer,'product_index',0,'amount','60.10','method','Cash'));
 if response<>again then raise exception 'Payment retry changed result'; end if;
 if (select count(*) from "Axelera-Trading-Plus".payments where purchase_id=purchase)<>1 then raise exception 'Payment was duplicated'; end if;
 select sum(amount) into balance from "Axelera-Trading-Plus".agent_cash_ledger where agent_id=actor;
 if balance<>60.10 then raise exception 'Cash ledger incorrect'; end if;
 begin
   perform public.agent_mutation(actor,'payment_create','__sqltest_overpay',jsonb_build_object('customer_id',customer,'product_index',0,'amount','40.00','method','Cash'));
   raise exception 'Overpayment was accepted';
 exception when raise_exception then if sqlerrm='Overpayment was accepted' then raise; end if; end;
 if (select sum(amount) from "Axelera-Trading-Plus".payments where purchase_id=purchase)<>60.10 then raise exception 'Rejected payment changed balance'; end if;
 perform public.agent_mutation(actor,'payment_create','__sqltest_payment2',jsonb_build_object('customer_id',customer,'product_index',0,'amount','39.90','method','Cash'));
 perform public.agent_mutation(actor,'package_submit','__sqltest_package',jsonb_build_object('customer_id',customer,'product_index',0));
 select _id into package from "Axelera-Trading-Plus".packages where purchase_id=purchase;
 perform public.inventory_mutation(inventory,'package_transition','__sqltest_reserve',jsonb_build_object('package_id',package,'status','packaging','location_id',location));
 if (select reserved from "Axelera-Trading-Plus".inventory_balances where product_id=product and location_id=location)<>1 then raise exception 'Reservation failed'; end if;
 begin
   perform public.inventory_mutation(inventory,'stock_adjust','__sqltest_negative',jsonb_build_object('location_id',location,'reason','test','lines',jsonb_build_array(jsonb_build_object('product_id',product,'quantity_change',-2))));
   raise exception 'Reserved stock was removed';
 exception when check_violation then null; end;
 perform public.inventory_mutation(inventory,'package_transition','__sqltest_dispatch',jsonb_build_object('package_id',package,'status','delivering'));
 perform public.inventory_mutation(inventory,'package_transition','__sqltest_dispatch',jsonb_build_object('package_id',package,'status','delivering'));
 if (select quantity from "Axelera-Trading-Plus".inventory_balances where product_id=product and location_id=location)<>1 then raise exception 'Dispatch was duplicated'; end if;
 snapshot:=public.agent_completed_cards(actor,current_date,current_date);
 if (snapshot->>'total')::integer<>1 or (snapshot#>>'{totals,total_paid}')::numeric<>100 then raise exception 'Completed card totals incorrect'; end if;
 snapshot:=public.agent_completed_cards(other_agent,current_date,current_date);
 if (snapshot->>'total')::integer<>0 then raise exception 'Completed cards leaked another agent'; end if;
 snapshot:=public.agent_workspace(actor,customer);
 if snapshot#>>'{customers,0,name}'<>'Test Customer' or (snapshot#>>'{purchases,0,amount_paid}')::numeric<>100 then raise exception 'Native customer workspace returned incorrect balances'; end if;
 begin
   perform public.agent_workspace(other_agent,customer);
   raise exception 'Cross-agent read was accepted';
 exception when insufficient_privilege then null; end;
 -- Verified MoMo is durable and idempotent, with no cash-ledger credit.
 insert into "Axelera-Trading-Plus".paystack_attempts(reference,actor_id,customer_id,amount,amount_pesewas,request_key,payment_type)
 values('__sqltest_momo',actor,customer,10,1000,'__sqltest_momo','SUSU');
 response:=public.finalize_provider_payment('__sqltest_momo','{"reference":"__sqltest_momo","status":"success","amount":1000,"currency":"GHS","channel":"mobile_money"}');
 again:=public.finalize_provider_payment('__sqltest_momo','{"reference":"__sqltest_momo","status":"success","amount":1000,"currency":"GHS","channel":"mobile_money"}');
 if response<>again then raise exception 'MoMo idempotency failed'; end if;
 if (select sum(amount) from "Axelera-Trading-Plus".agent_cash_ledger where agent_id=actor)<>100 then raise exception 'MoMo credited cash'; end if;
 if has_function_privilege('anon','public.agent_mutation(text,text,text,jsonb)','execute') then raise exception 'Anonymous mutation access exists'; end if;
 if has_function_privilege('authenticated','public.inventory_mutation(text,text,text,jsonb)','execute') then raise exception 'Public inventory access exists'; end if;
end $test$;
rollback;
