create or replace function public.agent_support_mutation(p_actor text,p_operation text,p_request_key text,p_data jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; prior "Axelera-Trading-Plus".workflow_requests; target "Axelera-Trading-Plus".users;
 result jsonb; cid text; item jsonb; task_count integer:=0;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if p_request_key is null or length(p_request_key) not between 8 and 200 then raise exception 'Request key required'; end if;
 perform pg_advisory_xact_lock(hashtextextended('support:'||p_actor||':'||p_request_key,0));
 select * into prior from "Axelera-Trading-Plus".workflow_requests where actor_id=p_actor and request_key=p_request_key;
 if found then
  if prior.operation<>'support:'||p_operation or prior.payload<>p_data then raise exception using errcode='23505',message='Request key reused'; end if;
  return prior.result;
 end if;
 if p_operation='todo_create' then
  if u.role not in ('agent','manager','executive','admin') then raise exception using errcode='42501',message='Access denied'; end if;
  if length(trim(coalesce(p_data->>'title',''))) not between 1 and 500 or p_data->>'priority' not in ('Low','Medium','High','Normal','Important','Urgent') then raise exception 'Invalid todo'; end if;
  insert into "Axelera-Trading-Plus".agent_todos(agent_id,title,due_date,priority) values(p_actor,trim(p_data->>'title'),(p_data->>'due_date')::date,p_data->>'priority') returning to_jsonb(agent_todos.*) into item;
  result:=jsonb_build_object('ok',true,'task',item);
 elsif p_operation='customer_activity' then
  cid:=p_data->>'customer_id';
  if u.role<>'agent' or not ("Axelera-Trading-Plus".can_access_customer(p_actor,cid) or exists(select 1 from "Axelera-Trading-Plus".agent_complaints where agent_id=p_actor and customer_id=cid)) then raise exception using errcode='42501',message='Customer not accessible'; end if;
  insert into "Axelera-Trading-Plus".customer_activities(customer_id,actor_id,title,note,activity_type)
   values(cid,p_actor,p_data->>'title',p_data->>'note',coalesce(p_data->>'activity_type','manual')) returning to_jsonb(customer_activities.*) into item;
  result:=jsonb_build_object('ok',true,'activity',item||jsonb_build_object('type',item->>'activity_type','timestamp',item->>'created_at','created_by_name',u.name));
 elsif p_operation='task_create' then
  if u.role not in ('manager','admin','executive') then raise exception using errcode='42501',message='Task management required'; end if;
  if length(trim(coalesce(p_data->>'message',''))) not between 1 and 5000 then raise exception 'Task message required'; end if;
  if coalesce(p_data->>'target_role','agent') not in ('agent','manager','admin') or (u.role='manager' and coalesce(p_data->>'target_role','agent')<>'agent') or (u.role='admin' and p_data->>'target_role'='admin') then raise exception using errcode='42501',message='Invalid target role'; end if;
  for target in select * from "Axelera-Trading-Plus".users where role=coalesce(p_data->>'target_role','agent') and is_active
   and (u.role<>'manager' or manager_id=p_actor) and (p_data->>'recipient_id'='all' or _id=p_data->>'recipient_id') loop
   cid:=nullif(p_data->>'customer_id','');
   if cid is not null and not exists(select 1 from "Axelera-Trading-Plus".customers where _id=cid and agent_id=target._id) then raise exception 'Customer is not owned by this agent'; end if;
   insert into "Axelera-Trading-Plus".agent_tasks(agent_id,title,message,created_by,customer_id,image_url,due_date,priority)
    values(target._id,left(trim(p_data->>'message'),200),p_data->>'message',p_actor,cid,nullif(p_data->>'image_url',''),nullif(p_data->>'due_date','')::date,coalesce(p_data->>'priority','Normal'));
   task_count:=task_count+1;
  end loop;
  if task_count=0 then raise exception using errcode='42501',message='No accessible agent recipients'; end if;
  result:=jsonb_build_object('ok',true,'count',task_count);
 else raise exception 'Unsupported support operation'; end if;
 insert into "Axelera-Trading-Plus".workflow_requests values(p_actor,p_request_key,'support:'||p_operation,p_data,result,now());
 return result;
end; $$;

revoke all on function public.agent_support_mutation(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.agent_support_mutation(text,text,text,jsonb) to service_role;
notify pgrst,'reload schema';
