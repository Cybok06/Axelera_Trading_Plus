begin;
do $test$
declare exec_id text:='__cards_exec'; manager text:='__cards_mgr'; agent text:='__cards_agent'; other_agent text:='__cards_other';
 pid text:='__cards_product'; customer text; r jsonb;
begin
 insert into "Axelera-Trading-Plus".users(_id,username,password,role,name,account_group_id,manager_id)
 select id,id,'$2b$12$YqCs6KIRx9qAP3Ks/iJsguXO8z2MD7wU.XZTHqJ45t66rJ1G2L.f6',role,id,id,manager_id
 from (values(exec_id,'executive',null::text),(manager,'manager',exec_id),(agent,'agent',manager),(other_agent,'agent',exec_id)) v(id,role,manager_id);
 insert into "Axelera-Trading-Plus".products(_id,name,cash_price,installment_price) values(pid,'Card Test Product',100,100);
 perform public.product_card_mutation(exec_id,'save','__cards_save',jsonb_build_object('product_id',pid,'qty',10));
 perform public.product_card_mutation(exec_id,'transfer','__cards_to_mgr',jsonb_build_object('product_id',pid,'qty',5,'recipient_id',manager));
 perform public.product_card_mutation(manager,'transfer','__cards_to_agent',jsonb_build_object('product_id',pid,'qty',3,'recipient_id',agent));
 perform public.product_card_mutation(manager,'transfer','__cards_to_agent',jsonb_build_object('product_id',pid,'qty',3,'recipient_id',agent));
 if (select available_qty from "Axelera-Trading-Plus".product_card_balance where holder_id=agent and product_id=pid)<>3 then raise exception 'Transfer retried twice'; end if;
 begin
  perform public.product_card_mutation(manager,'transfer','__cards_cross_team',jsonb_build_object('product_id',pid,'qty',1,'recipient_id',other_agent));
  raise exception 'Wrong-team transfer accepted';
 exception when insufficient_privilege then null; end;
 r:=public.agent_mutation(agent,'customer_create','__cards_customer','{"name":"Card customer","phone_number":"0200000000"}');
 customer:=r->>'customer_id';
 perform public.agent_mutation(agent,'purchase_create','__cards_purchase',jsonb_build_object('customer_id',customer,'product_id',pid));
 perform public.agent_mutation(agent,'purchase_create','__cards_purchase',jsonb_build_object('customer_id',customer,'product_id',pid));
 if (select available_qty from "Axelera-Trading-Plus".product_card_balance where holder_id=agent and product_id=pid)<>2 then raise exception 'Purchase card consumption not atomic/idempotent'; end if;
 perform public.product_card_mutation(agent,'consume','__cards_manual',jsonb_build_object('product_id',pid,'qty',2));
 perform public.agent_mutation(agent,'purchase_create','__cards_shortage',jsonb_build_object('customer_id',customer,'product_id',pid));
 if (select sum(shortage_qty) from "Axelera-Trading-Plus".product_card_consumption where agent_id=agent)<>1 then raise exception 'Card shortage missing'; end if;
 r:=public.product_card_workspace(agent);
 if (r#>>'{balances,0,available_qty}')::integer<>0 or (r#>>'{balances,0,consumed_qty}')::integer<>4 then raise exception 'Agent card balance wrong'; end if;
 r:=public.product_card_workspace(other_agent);
 if jsonb_array_length(r->'balances')<>0 then raise exception 'Card balance leaked another agent'; end if;
 if has_function_privilege('anon','public.product_card_mutation(text,text,text,jsonb)','execute') then raise exception 'Card mutation exposed'; end if;
end;
$test$;
rollback;
