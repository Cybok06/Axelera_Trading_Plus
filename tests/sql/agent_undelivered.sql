begin;
do $test$
declare agent text:='__missing_agent'; manager text:='__missing_manager'; inv text:='__missing_inventory'; other text:='__missing_other';
 customer text; r jsonb; item text;
begin
 insert into "Axelera-Trading-Plus".users(_id,username,password,role,name,account_group_id,manager_id,branch)
 select id,id,'$2b$12$YqCs6KIRx9qAP3Ks/iJsguXO8z2MD7wU.XZTHqJ45t66rJ1G2L.f6',role,id,id,manager_id,'Accra'
 from (values(manager,'manager',null::text),(inv,'inventory',null::text),(agent,'agent',manager),(other,'agent',manager)) v(id,role,manager_id);
 insert into "Axelera-Trading-Plus".products(_id,name,cash_price,installment_price) values('__missing_product','Test Package',100,100);
 r:=public.agent_mutation(agent,'customer_create','__missing_customer','{"name":"Missing customer","phone_number":"0200000000"}');customer:=r->>'customer_id';
 perform public.agent_mutation(agent,'purchase_create','__missing_purchase',jsonb_build_object('customer_id',customer,'product_id','__missing_product'));
 r:=public.undelivered_mutation(agent,'create','__missing_create',jsonb_build_object('customer_id',customer,'product_index',0,'components','[]'::jsonb,'manual_items','[{"name":"Cable","undelivered_qty":1}]'::jsonb));item:=r->>'id';
 r:=public.undelivered_workspace(other);
 if (r->>'total')::integer<>0 then raise exception 'Missing-products list leaked another agent'; end if;
 r:=public.undelivered_workspace(inv);
 if (r->>'total')::integer<>0 then raise exception 'Inventory saw an unsent missing-product record'; end if;
 begin
  perform public.undelivered_mutation(other,'status','__missing_cross_status',jsonb_build_object('id',item,'status','preparing'));
  raise exception 'Cross-agent missing-product mutation accepted';
 exception when insufficient_privilege then null; end;
 perform public.undelivered_mutation(manager,'send','__missing_send',jsonb_build_object('id',item));
 r:=public.undelivered_workspace(inv);
 if (r->>'total')::integer<>1 then raise exception 'Sent record not in inventory queue'; end if;
 begin
  perform public.undelivered_mutation(inv,'inventory_update','__missing_stale',jsonb_build_object('id',item,'version',1,'status','products_in','reason','Received'));
  raise exception 'Stale version accepted';
 exception when unique_violation then null; end;
 perform public.undelivered_mutation(inv,'inventory_update','__missing_in',jsonb_build_object('id',item,'version',2,'status','products_in','reason','Received'));
 insert into "Axelera-Trading-Plus".uploaded_images(actor_id,provider,url) values(agent,'test','https://example.com/missing-evidence');
 perform public.undelivered_mutation(agent,'status','__missing_delivered',jsonb_build_object('id',item,'version',3,'status','delivered','evidence_url','https://example.com/missing-evidence'));
 r:=public.undelivered_workspace(agent);
 if (r#>>'{counts,pending_total}')::integer<>0 then raise exception 'Delivered record still counted as open'; end if;
 if has_function_privilege('anon','public.undelivered_mutation(text,text,text,jsonb)','execute') then raise exception 'Missing-product mutation exposed'; end if;
end;
$test$;
rollback;
