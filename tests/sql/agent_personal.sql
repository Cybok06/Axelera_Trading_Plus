-- Agent self-service transaction checks. Nothing persists after rollback.
begin;
do $test$
declare actor text:='__personal_agent'; other_actor text:='__personal_other'; r jsonb; replay jsonb; item text;
 today date:=(now() at time zone 'Africa/Accra')::date;
begin
 insert into "Axelera-Trading-Plus".users(_id,username,password,role,name,account_group_id,settings)
 select id,id,'$2b$12$YqCs6KIRx9qAP3Ks/iJsguXO8z2MD7wU.XZTHqJ45t66rJ1G2L.f6','agent',id,id,
  '{"leave_policy":{"types":{"Annual":{"max_days":2}},"carry_over_max":0}}'::jsonb
 from unnest(array[actor,other_actor]) id;
 begin
  perform public.agent_personal_mutation(actor,'attendance','__personal_bad_lunch','{"action":"lunch_start"}');
  raise exception 'Lunch before clock-in accepted';
 exception when raise_exception then if sqlerrm='Lunch before clock-in accepted' then raise; end if; end;
 if exists(select 1 from "Axelera-Trading-Plus".attendance_workdays where user_id=actor) then raise exception 'Rejected action left a workday'; end if;
 r:=public.agent_personal_mutation(actor,'attendance','__personal_clock_in','{"action":"report_to_work"}');
 replay:=public.agent_personal_mutation(actor,'attendance','__personal_clock_in','{"action":"report_to_work"}');
 if r<>replay then raise exception 'Clock-in retry changed result'; end if;
 perform public.agent_personal_mutation(actor,'attendance','__personal_lunch_start','{"action":"lunch_start"}');
 perform public.agent_personal_mutation(actor,'attendance','__personal_lunch_return','{"action":"lunch_return"}');
 perform public.agent_personal_mutation(actor,'attendance','__personal_clock_out','{"action":"leave_office"}');
 if (select jsonb_array_length(events) from "Axelera-Trading-Plus".attendance_workdays where user_id=actor)<>4 then raise exception 'Incorrect attendance history'; end if;
 r:=public.agent_personal_mutation(actor,'activity_add','__personal_activity',jsonb_build_object('activity_date',today,'title','Customer visit','category','Field Visit','priority','Normal'));
 item:=r#>>'{record,id}';
 if item is null then raise exception 'Activity response missing saved ID'; end if;
 begin
  perform public.agent_personal_mutation(other_actor,'activity_delete','__personal_cross_delete',jsonb_build_object('id',item));
  raise exception 'Cross-agent activity delete accepted';
 exception when insufficient_privilege then null; end;
 perform public.agent_personal_mutation(actor,'activity_delete','__personal_own_delete',jsonb_build_object('id',item));
 if not (select is_deleted from "Axelera-Trading-Plus".user_daily_activities where _id=item::uuid) then raise exception 'Activity not deleted'; end if;
 begin
  perform public.agent_personal_mutation(actor,'leave_request','__personal_excess_leave',jsonb_build_object('start_date',today+2,'days',3,'leave_type','Annual','reason','Test'));
  raise exception 'Excess entitlement accepted';
 exception when raise_exception then if sqlerrm='Excess entitlement accepted' then raise; end if; end;
 r:=public.agent_personal_mutation(actor,'leave_request','__personal_leave',jsonb_build_object('start_date',today+2,'days',1,'leave_type','Annual','reason','Test'));
 if r->>'status'<>'Pending' then raise exception 'Self-service leave approved itself'; end if;
 begin
  perform public.agent_personal_mutation(actor,'leave_request','__personal_overlap',jsonb_build_object('start_date',today+2,'days',1,'leave_type','Sick','reason','Test'));
  raise exception 'Overlapping request accepted';
 exception when raise_exception then if sqlerrm='Overlapping request accepted' then raise; end if; end;
 insert into "Axelera-Trading-Plus".hr_critical_days(date,label) values(today+5,'Test critical day');
 begin
  perform public.agent_personal_mutation(actor,'leave_request','__personal_critical',jsonb_build_object('start_date',today+5,'days',1,'leave_type','Annual','reason','Test'));
  raise exception 'Critical-day conflict accepted';
 exception when raise_exception then if sqlerrm='Critical-day conflict accepted' then raise; end if; end;
 if has_function_privilege('anon','public.agent_personal_mutation(text,text,text,jsonb)','execute') then raise exception 'Personal mutation RPC exposed'; end if;
end;
$test$;
rollback;
