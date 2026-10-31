create function public.agent_confirm_delivery(p_actor text,p_customer text,p_index integer,p_evidence text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; pack "Axelera-Trading-Plus".packages;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role<>'agent' or not "Axelera-Trading-Plus".can_access_customer(p_actor,p_customer) then raise exception using errcode='42501',message='Agent ownership required'; end if;
 select * into pack from "Axelera-Trading-Plus".packages where customer_id=p_customer and product_index=p_index and agent_id=p_actor for update;
 if not found then raise exception 'Package not found'; end if;
 if pack.status='delivered' then return jsonb_build_object('ok',true,'message','Delivery already recorded'); end if;
 if pack.status<>'delivering' then raise exception 'Inventory must dispatch this package before delivery confirmation'; end if;
 if not exists(select 1 from "Axelera-Trading-Plus".uploaded_images where actor_id=p_actor and url=p_evidence) then raise exception 'A delivery photo uploaded by this agent is required'; end if;
 update "Axelera-Trading-Plus".packages set status='delivered',updated_at=now(),metadata=metadata||jsonb_build_object('delivery_evidence',jsonb_build_object('image_url',p_evidence,'captured_at',now(),'actor_id',p_actor)) where _id=pack._id;
 update "Axelera-Trading-Plus".customer_purchases set status='delivered' where _id=pack.purchase_id;
 insert into "Axelera-Trading-Plus".activity_logs(user_id,action,details) values(p_actor,'delivery_confirmed',jsonb_build_object('package_id',pack._id));
 return jsonb_build_object('ok',true,'message','Delivery recorded','package_id',pack._id);
end; $$;
revoke all on function public.agent_confirm_delivery(text,text,integer,text) from public,anon,authenticated;
grant execute on function public.agent_confirm_delivery(text,text,integer,text) to service_role;
create view public.agent_packages with(security_invoker=true) as
select pk.*,c.name as customer_name,c.phone_number as customer_phone,p.product_name,p.quantity
from "Axelera-Trading-Plus".packages pk
join "Axelera-Trading-Plus".customers c on c._id=pk.customer_id
join "Axelera-Trading-Plus".customer_purchases p on p._id=pk.purchase_id;
revoke all on public.agent_packages from public,anon,authenticated;
grant select on public.agent_packages to service_role;

create function public.login_statistics(p_user text,p_days integer default 30)
returns jsonb language sql stable security invoker set search_path='' as $$
 select jsonb_build_object('last_login',(select max(timestamp) from "Axelera-Trading-Plus".login_logs where user_id=p_user),
   'total_logins',count(*),'unique_ips',count(distinct details->>'ip'),'unique_devices',count(distinct details#>>'{device,raw}'))
 from "Axelera-Trading-Plus".login_logs where user_id=p_user and timestamp>=now()-make_interval(days=>greatest(1,least(p_days,365)));
$$;
revoke all on function public.login_statistics(text,integer) from public,anon,authenticated;
grant execute on function public.login_statistics(text,integer) to service_role;
notify pgrst,'reload schema';
