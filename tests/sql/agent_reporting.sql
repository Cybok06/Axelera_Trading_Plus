-- Execute after the agent_reporting migration with a privileged test connection.
-- All test users, payments and audit entries are rolled back.
begin;
do $test$
declare
 actor text:='__report_agent'; other_actor text:='__report_other'; report jsonb; complaint text;
 today date:=(now() at time zone 'Africa/Accra')::date;
begin
 insert into "Axelera-Trading-Plus".users(_id,username,password,role,name,account_group_id)
 select id,id,'$2b$12$YqCs6KIRx9qAP3Ks/iJsguXO8z2MD7wU.XZTHqJ45t66rJ1G2L.f6','agent',id,id
 from unnest(array[actor,other_actor]) id;
 insert into "Axelera-Trading-Plus".customers(_id,name,agent_id)
 values('__report_customer','Report Customer',actor),('__report_other_customer','Other Customer',other_actor);
 insert into "Axelera-Trading-Plus".payments(_id,customer_id,agent_id,date,payment_type,amount,method)
 select '__report_payment_'||n,'__report_customer',actor,today,'PRODUCT',1.01,'Cash' from generate_series(1,401) n;
 insert into "Axelera-Trading-Plus".payments(_id,customer_id,agent_id,date,payment_type,amount)
 values('__report_other_payment','__report_other_customer',other_actor,today,'PRODUCT',10000),
       ('__report_withdrawal','__report_customer',actor,today,'WITHDRAWAL',1);
 insert into "Axelera-Trading-Plus".payments(_id,customer_id,agent_id,date,payment_type,amount,voided_at)
 values('__report_voided','__report_customer',actor,today,'PRODUCT',10000,now());
 report:=public.agent_reporting(actor,today,today);
 if (report->>'total_sales')::numeric<>405.01 or (report->>'payments_count')::integer<>401 then
   raise exception 'Report truncated, included another agent, included a withdrawal or included voided payments';
 end if;
 if (report->>'customers_paid')::integer<>1 then raise exception 'Customer count is wrong'; end if;
 report:=public.agent_payment_listing(actor,today);
 if (report->>'total_customers')::integer<>1 or jsonb_array_length(report#>'{groups,0,receipt_records}')<>402 then
   raise exception 'Daily payment listing lost payments or leaked another customer';
 end if;
 insert into "Axelera-Trading-Plus".agent_complaints(agent_id,customer_id,title)
 values(actor,'__report_customer','Delivery missing') returning _id into complaint;
 perform public.agent_complaint_status(actor,complaint,'Resolved');
 perform public.agent_complaint_status(actor,complaint,'Resolved');
 if (select jsonb_array_length(replies) from "Axelera-Trading-Plus".agent_complaints where _id=complaint)<>1 then
   raise exception 'Status retry duplicated the audit history';
 end if;
 if (select date_closed is null from "Axelera-Trading-Plus".agent_complaints where _id=complaint) then
   raise exception 'Resolved complaint has no closure timestamp';
 end if;
 begin
   perform public.agent_complaint_status(other_actor,complaint,'In Progress');
   raise exception 'Cross-agent complaint update was accepted';
 exception when insufficient_privilege then null; end;
 report:=public.agent_complaint_listing(actor,'resolved','','Report Customer');
 if (report->>'total')::integer<>1 then raise exception 'Customer search did not match assigned complaint'; end if;
 report:=public.agent_complaint_listing(other_actor);
 if (report#>>'{stats,total}')::integer<>0 then raise exception 'Complaint list leaked another agent'; end if;
 if has_function_privilege('anon','public.agent_reporting(text,date,date,integer)','execute') or
    has_function_privilege('authenticated','public.agent_complaint_status(text,text,text)','execute') then
   raise exception 'Server-only agent functions are publicly executable';
 end if;
end;
$test$;
rollback;
