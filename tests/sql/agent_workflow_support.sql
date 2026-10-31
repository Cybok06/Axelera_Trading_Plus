begin;
do $test$
declare manager text:='__support_manager'; agent text:='__support_agent'; other text:='__support_other';r jsonb;customer text;
begin
 insert into "Axelera-Trading-Plus".users(_id,username,password,role,name,account_group_id,manager_id)
 select id,id,'$2b$12$YqCs6KIRx9qAP3Ks/iJsguXO8z2MD7wU.XZTHqJ45t66rJ1G2L.f6',role,id,id,manager_id
 from (values(manager,'manager',null::text),(agent,'agent',manager),(other,'agent',null::text)) v(id,role,manager_id);
 r:=public.agent_mutation(agent,'customer_create','__support_customer','{"name":"Support Customer","phone_number":"0200000000"}');customer:=r->>'customer_id';
 perform public.agent_support_mutation(manager,'task_create','__support_task',jsonb_build_object('recipient_id',agent,'customer_id',customer,'message','Follow up'));
 perform public.agent_support_mutation(manager,'task_create','__support_task',jsonb_build_object('recipient_id',agent,'customer_id',customer,'message','Follow up'));
 if (select count(*) from "Axelera-Trading-Plus".agent_tasks where agent_id=agent)<>1 then raise exception 'Task retried twice';end if;
 begin
  perform public.agent_support_mutation(manager,'task_create','__support_wrong_team',jsonb_build_object('recipient_id',other,'message','Wrong team'));
  raise exception 'Wrong-team task accepted';
 exception when insufficient_privilege then null;end;
 perform public.agent_support_mutation(agent,'todo_create','__support_todo',jsonb_build_object('title','Visit customer','due_date',current_date,'priority','Normal'));
 begin
  perform public.agent_support_mutation(agent,'todo_create','__support_todo',jsonb_build_object('title','Changed','due_date',current_date,'priority','Normal'));
  raise exception 'Todo key reuse accepted';
 exception when unique_violation then null;end;
 perform public.agent_support_mutation(agent,'customer_activity','__support_note',jsonb_build_object('customer_id',customer,'title','Follow up','note','Called customer'));
 r:=public.agent_customer_timeline(agent,customer);
 if jsonb_array_length(r->'activities')<>1 then raise exception 'Customer timeline missing note';end if;
 begin
  perform public.agent_customer_timeline(other,customer);
  raise exception 'Cross-agent customer timeline leaked';
 exception when insufficient_privilege then null;end;
 if has_function_privilege('anon','public.agent_support_mutation(text,text,text,jsonb)','execute') then raise exception 'Support RPC exposed';end if;
end;
$test$;
rollback;
