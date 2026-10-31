begin;
do $test$
declare manager text:='__pay_manager';hr text:='__pay_hr';agent text:='__pay_agent';other_agent text:='__pay_other';r jsonb;batch text;
begin
 insert into "Axelera-Trading-Plus".users(_id,username,password,role,name,account_group_id,manager_id)
 select id,id,'$2b$12$YqCs6KIRx9qAP3Ks/iJsguXO8z2MD7wU.XZTHqJ45t66rJ1G2L.f6',role,id,id,manager_id
 from (values(manager,'manager',null::text),(hr,'hr',null::text),(agent,'agent',manager),(other_agent,'agent',null::text)) v(id,role,manager_id);
 r:=public.agent_payroll_management(manager,'save','__pay_save',jsonb_build_object('month',date_trunc('month',current_date)::date,'items',jsonb_build_array(jsonb_build_object('agent_id',agent,'base_salary',100,'commission',10))));batch:=r->>'payroll_id';
 if exists(select 1 from "Axelera-Trading-Plus".employee_payroll_entries where employee_id=agent) then raise exception 'Draft payroll published';end if;
 begin
  perform public.agent_payroll_management(manager,'save','__pay_wrong_team',jsonb_build_object('month',date_trunc('month',current_date)::date,'items',jsonb_build_array(jsonb_build_object('agent_id',other_agent,'base_salary',100))));
  raise exception 'Wrong-team payroll accepted';
 exception when insufficient_privilege then null;end;
 perform public.agent_payroll_management(manager,'submit','__pay_submit',jsonb_build_object('month',date_trunc('month',current_date)::date));
 perform public.agent_payroll_management(hr,'review_save','__pay_review',jsonb_build_object('payroll_id',batch,'items',jsonb_build_array(jsonb_build_object('agent_id',agent,'tips_amount',5,'deduction_amount',15))));
 perform public.agent_payroll_management(hr,'review_batch','__pay_approve',jsonb_build_object('payroll_id',batch,'action','approve_all'));
 perform public.agent_payroll_management(hr,'review_batch','__pay_approve',jsonb_build_object('payroll_id',batch,'action','approve_all'));
 if (select count(*) from "Axelera-Trading-Plus".employee_payroll_entries where employee_id=agent)<>1 then raise exception 'Approved payroll duplicated';end if;
 if not exists(select 1 from "Axelera-Trading-Plus".employee_payroll_entries where employee_id=agent and status='Approved' and gross_pay=115 and deduction_amount=15 and net_pay=100) then raise exception 'Published payroll figures incorrect';end if;
 begin
  perform public.agent_payroll_batches(agent);
  raise exception 'Agent accessed payroll management';
 exception when insufficient_privilege then null;end;
 if has_function_privilege('anon','public.agent_payroll_management(text,text,text,jsonb)','execute') then raise exception 'Payroll mutation exposed';end if;
end;
$test$;
rollback;
