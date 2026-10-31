create function public.agent_completed_cards(p_actor text,p_start date,p_end date,p_status text default '',p_page integer default 1)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role<>'agent' then raise exception using errcode='42501',message='Agent required'; end if;
 if p_start is null or p_end is null or p_end<p_start or p_end-p_start>3660 or p_page not between 1 and 100000
  or p_status not in ('','pending','packaging','delivering','delivered','cancelled','closed','unknown') then raise exception 'Invalid completed card filters'; end if;
 with visible as materialized (
  select pk.*,pk.customer_id customer_id_str,c.name customer_name,c.phone_number customer_phone,
   p.product_name,pr.image_url product_image,p.quantity qty_resolved,p.total_price product_total_resolved,
   coalesce((select sum(case when pay.payment_type='WITHDRAWAL' then -pay.amount else pay.amount end)
    from "Axelera-Trading-Plus".payments pay where pay.purchase_id=p._id and pay.voided_at is null),0) total_paid_selected_product,
   u.name agent_name,u.branch agent_branch,manager.name manager_name,p.purchase_type,
   p.purchase_type source,pk.status status_code,
   case pk.status when 'pending' then 'Not delivered' when 'packaging' then 'Packaging' when 'delivering' then 'Delivering' when 'delivered' then 'Delivered' else 'Unknown' end status_label
  from "Axelera-Trading-Plus".packages pk
  join "Axelera-Trading-Plus".customers c on c._id=pk.customer_id
  join "Axelera-Trading-Plus".customer_purchases p on p._id=pk.purchase_id
  left join "Axelera-Trading-Plus".products pr on pr._id=p.product_id
  left join "Axelera-Trading-Plus".users manager on manager._id=pk.manager_id
  where pk.agent_id=p_actor and c.agent_id=p_actor and pk.created_at>=p_start and pk.created_at<p_end+1
   and (p_status='' or pk.status=p_status)
 ) select jsonb_build_object(
  'total',(select count(*) from visible),
  'rows',coalesce((select jsonb_agg(to_jsonb(v) order by created_at desc,_id) from
   (select * from visible order by created_at desc,_id offset (p_page-1)*30 limit 30) v),'[]'::jsonb),
  'totals',jsonb_build_object('total_completed',(select count(*) from visible),
   'total_qty',coalesce((select sum(qty_resolved) from visible),0),
   'total_paid',coalesce((select sum(total_paid_selected_product) from visible),0),
   'total_value',coalesce((select sum(product_total_resolved) from visible),0),
   'delivered',(select count(*) from visible where status='delivered'),
   'total_profit',null,'profit_available',false),
  'delivery',coalesce((select jsonb_object_agg(status,count) from (select status,count(*) count from visible group by status) s),'{}'::jsonb),
  'trend',coalesce((select jsonb_agg(to_jsonb(s) order by _id) from (select (created_at at time zone 'Africa/Accra')::date _id,count(*) count from visible group by 1) s),'[]'::jsonb),
  'top_branches',coalesce((select jsonb_agg(to_jsonb(s)) from (select agent_branch _id,count(*) count from visible group by agent_branch order by count desc,agent_branch limit 8) s),'[]'::jsonb),
  'top_agents',coalesce((select jsonb_agg(to_jsonb(s)) from (select agent_id _id,agent_name,count(*) count from visible group by agent_id,agent_name order by count desc,agent_id limit 8) s),'[]'::jsonb),
  'top_products',coalesce((select jsonb_agg(to_jsonb(s)) from (select product_name _id,count(*) count from visible group by product_name order by count desc,product_name limit 8) s),'[]'::jsonb)
 ) into result;
 return result;
end; $$;
revoke all on function public.agent_completed_cards(text,date,date,text,integer) from public,anon,authenticated;
grant execute on function public.agent_completed_cards(text,date,date,text,integer) to service_role;
notify pgrst,'reload schema';
