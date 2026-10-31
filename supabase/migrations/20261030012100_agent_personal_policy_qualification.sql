create or replace function public.agent_personal_mutation(p_actor text,p_operation text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
 u "Axelera-Trading-Plus".users; prior "Axelera-Trading-Plus".workflow_requests;
 attendance "Axelera-Trading-Plus".attendance_workdays; policy "Axelera-Trading-Plus".work_time_settings;
 result jsonb; action text:=p_data->>'action'; today date:=(now() at time zone 'Africa/Accra')::date;
 expected timestamptz; scheduled boolean; late boolean; entry jsonb; item_id uuid;
 first_day date; day_count integer; leave_kind text; allowed_days integer; used_days integer; config jsonb;
 previous_used integer; carry_max integer;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role<>'agent' then raise exception using errcode='42501',message='Agent required'; end if;
 if p_request_key is null or length(p_request_key) not between 8 and 200 then raise exception 'Request key required'; end if;
 perform pg_advisory_xact_lock(hashtextextended('agent-personal:'||p_actor,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
  if prior.operation<>'personal:'||p_operation or prior.payload<>p_data then raise exception using errcode='23505',message='Request key reused with different data'; end if;
  return prior.result;
 end if;
 if p_operation='attendance' then
  if action is null or action not in ('report_to_work','lunch_start','lunch_return','leave_office') then raise exception 'Invalid attendance action'; end if;
  insert into "Axelera-Trading-Plus".attendance_workdays(user_id,attendance_date,role,branch)
   values(p_actor,today,u.role,u.branch) on conflict(user_id,attendance_date) do nothing;
  select * into attendance from "Axelera-Trading-Plus".attendance_workdays where user_id=p_actor and attendance_date=today for update;
  if attendance.leave_office_at is not null then raise exception 'Workday already closed'; end if;
  if action='report_to_work' and attendance.report_to_work_at is not null then raise exception 'Already reported to work'; end if;
  if action<>'report_to_work' and attendance.report_to_work_at is null then raise exception 'Report to work first'; end if;
  if action='lunch_start' and attendance.lunch_start_at is not null then raise exception 'Lunch already logged'; end if;
  if action='lunch_return' and (attendance.lunch_start_at is null or attendance.lunch_return_at is not null) then raise exception 'Lunch return is not available'; end if;
  if action='report_to_work' then
   select * into policy from "Axelera-Trading-Plus".work_time_settings where _id='organization';
   expected:=(today+coalesce(policy.start_time,'08:00'::time)) at time zone 'Africa/Accra';
   scheduled:=(extract(isodow from today)::integer-1)=any(coalesce(policy.workdays,array[0,1,2,3,4]));
   late:=scheduled and now()>expected+make_interval(mins=>coalesce(policy.grace_minutes,0));
   attendance.schedule:=jsonb_build_object('timezone','Africa/Accra','start_time',to_char(coalesce(policy.start_time,'08:00'::time),'HH24:MI'),
    'end_time',to_char(coalesce(policy.end_time,'17:00'::time),'HH24:MI'),'workdays',coalesce(policy.workdays,array[0,1,2,3,4]),
    'grace_minutes',coalesce(policy.grace_minutes,0),'scheduled_day',scheduled,'expected_start_at',expected,
    'is_late',late,'late_minutes',case when late then ceil(extract(epoch from now()-expected)/60)::integer else 0 end);
  end if;
  entry:=jsonb_build_object('action',action,'label',case action when 'report_to_work' then 'Report to Work' when 'lunch_start' then 'Lunch Start' when 'lunch_return' then 'Lunch Return' else 'Leave Office' end,
   'at',now(),'location',coalesce(p_data->'location','{}'::jsonb)||jsonb_build_object('captured_at',now()));
  update "Axelera-Trading-Plus".attendance_workdays set
   report_to_work_at=case when action='report_to_work' then now() else report_to_work_at end,
   lunch_start_at=case when action='lunch_start' then now() else lunch_start_at end,
   lunch_return_at=case when action='lunch_return' then now() else lunch_return_at end,
   leave_office_at=case when action='leave_office' then now() else leave_office_at end,
   schedule=attendance.schedule,events=jsonb_build_array(entry)||events,updated_at=now()
   where _id=attendance._id returning * into attendance;
  result:=jsonb_build_object('ok',true,'message','Attendance logged successfully.','attendance',to_jsonb(attendance));
 elsif p_operation='activity_add' then
  if p_data->>'category' not in ('Customer Follow-up','Sales','Collections','Field Visit','Meeting','Training','Stock / Inventory','Admin Work','Audit / Review','Planning','Branch Operations','Other') then raise exception 'Invalid category'; end if;
  if length(coalesce(p_data->>'details',''))>5000 or length(coalesce(p_data->>'outcome',''))>2000 or length(coalesce(p_data->>'location',''))>500 then raise exception 'Activity text too long'; end if;
  insert into "Axelera-Trading-Plus".user_daily_activities(user_id,activity_date,title,category,details,location,outcome,priority,sequence)
   values(p_actor,(p_data->>'activity_date')::date,trim(p_data->>'title'),p_data->>'category',coalesce(p_data->>'details',''),
    coalesce(p_data->>'location',''),coalesce(p_data->>'outcome',''),p_data->>'priority',
    (select coalesce(max(sequence),0)+1 from "Axelera-Trading-Plus".user_daily_activities where user_id=p_actor and activity_date=(p_data->>'activity_date')::date))
   returning to_jsonb(user_daily_activities.*) into entry;
  result:=jsonb_build_object('ok',true,'message','Activity logged.','record',entry||jsonb_build_object('id',entry->>'_id'));
 elsif p_operation='activity_delete' then
  update "Axelera-Trading-Plus".user_daily_activities set is_deleted=true,updated_at=now() where _id=(p_data->>'id')::uuid and user_id=p_actor returning _id into item_id;
  if not found then raise exception using errcode='42501',message='Activity not accessible'; end if;
  result:=jsonb_build_object('ok',true,'message','Activity removed.');
 elsif p_operation='leave_request' then
  first_day:=(p_data->>'start_date')::date;day_count:=(p_data->>'days')::integer;leave_kind:=p_data->>'leave_type';
  if first_day<today or day_count not between 1 and 366 then raise exception 'Invalid leave dates'; end if;
  if exists(select 1 from "Axelera-Trading-Plus".employee_leaves where employee_id=p_actor and status not in ('Cancelled','Rejected') and start_date<=first_day+day_count-1 and end_date>=first_day) then raise exception 'Leave overlaps an existing request'; end if;
  if exists(select 1 from "Axelera-Trading-Plus".hr_critical_days where not is_deleted and date between first_day and first_day+day_count-1) then raise exception 'Leave conflicts with critical days'; end if;
  select ls.policy into config from "Axelera-Trading-Plus".hr_leave_settings ls where ls.key='org_leave_policy';
  allowed_days:=coalesce((u.settings#>>array['leave_policy','types',leave_kind,'max_days'])::integer,(config#>>array['types',leave_kind,'max_days'])::integer);
  if leave_kind='Annual' and allowed_days>0 then
   carry_max:=coalesce((u.settings#>>'{leave_policy,carry_over_max}')::integer,(config->>'carry_over_max')::integer,5);
   select coalesce(sum(days),0) into previous_used from "Axelera-Trading-Plus".employee_leaves where employee_id=p_actor and leave_type='Annual' and status='Approved' and extract(year from start_date)=extract(year from first_day)-1;
   allowed_days:=allowed_days+least(greatest(carry_max,0),greatest(allowed_days-previous_used,0));
  end if;
  select coalesce(sum(days),0) into used_days from "Axelera-Trading-Plus".employee_leaves where employee_id=p_actor and leave_type=leave_kind and status='Approved' and extract(year from start_date)=extract(year from first_day);
  if allowed_days is not null and used_days+day_count>allowed_days then raise exception 'Leave entitlement exceeded'; end if;
  insert into "Axelera-Trading-Plus".employee_leaves(employee_id,start_date,days,leave_type,reason,requested_by)
   values(p_actor,first_day,day_count,leave_kind,trim(p_data->>'reason'),p_actor) returning _id into item_id;
  result:=jsonb_build_object('ok',true,'message','Leave request submitted.','leave_id',item_id,'status','Pending');
 else raise exception 'Unsupported personal operation'; end if;
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,'personal:'||p_operation,p_data,result,now());
 insert into "Axelera-Trading-Plus".activity_logs(user_id,action,details) values(p_actor,'personal.'||p_operation,jsonb_build_object('request_key',p_request_key));
 return result;
end; $$;
revoke all on function public.agent_personal_mutation(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.agent_personal_mutation(text,text,text,jsonb) to service_role;
notify pgrst,'reload schema';
