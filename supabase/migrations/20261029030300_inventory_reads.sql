create function public.inventory_workspace(p_actor text,p_page integer default 1,p_search text default '',p_product text default null)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('inventory','executive','admin') then raise exception using errcode='42501',message='Inventory access required'; end if;
 if p_page<1 or p_page>100000 or length(p_search)>200 then raise exception 'Invalid pagination'; end if;
 if u.role='inventory' and nullif(trim(u.branch),'') is null then raise exception using errcode='42501',message='Inventory branch is required'; end if;
 with locations as (
   select * from "Axelera-Trading-Plus".inventory_locations where active and (u.role in ('executive','admin') or branch=u.branch)
 ), balances as (
   select b.*,l.branch,l.name as location_name,l.code as location_code from "Axelera-Trading-Plus".inventory_balances b join locations l on l._id=b.location_id
 ), products as (
   select p.*,coalesce((select sum(b.quantity) from balances b where b.product_id=p._id),0) as total_stock,
     coalesce((select sum(b.reserved) from balances b where b.product_id=p._id),0) as reserved,
     coalesce((select jsonb_agg(to_jsonb(b)) from balances b where b.product_id=p._id),'[]'::jsonb) as entries
   from "Axelera-Trading-Plus".products p where active
 ), filtered as (
   select * from products where (p_product is null or _id=p_product)
     and (p_search='' or name ilike '%'||replace(replace(replace(p_search,'\','\\'),'%','\%'),'_','\_')||'%' escape '\')
 ), page as (
   select * from filtered order by name,_id offset (p_page-1)*50 limit 50
 )
 select jsonb_build_object(
   'products',coalesce((select jsonb_agg(to_jsonb(p)) from page p),'[]'::jsonb),
   'total',(select count(*) from filtered), 'page',p_page,'per_page',50,
   'locations',coalesce((select jsonb_agg(to_jsonb(l)) from locations l),'[]'::jsonb),
   'stats',jsonb_build_object('totalProducts',(select count(*) from products),'totalStock',coalesce((select sum(quantity) from balances),0),
     'reservedStock',coalesce((select sum(reserved) from balances),0),'inventoryValue',coalesce((select sum(quantity*unit_cost) from balances),0),
     'lowStockCount',(select count(*) from products where total_stock-reserved<=reorder_point)),
   'packages',coalesce((select jsonb_agg(to_jsonb(p)) from (
     select pk.*,c.name as customer_name,c.phone_number,p.product_name,p.quantity,p.total_price,
        coalesce((select sum(case when pay.payment_type='WITHDRAWAL' then -pay.amount else pay.amount end) from "Axelera-Trading-Plus".payments pay where pay.purchase_id=p._id and pay.voided_at is null),0) as amount_paid
     from "Axelera-Trading-Plus".packages pk join "Axelera-Trading-Plus".customers c on c._id=pk.customer_id
     join "Axelera-Trading-Plus".customer_purchases p on p._id=pk.purchase_id
     where u.role in ('executive','admin') or pk.branch=u.branch order by pk.created_at desc limit 300
   ) p),'[]'::jsonb)
 ) into result;
 return result;
end; $$;
revoke all on function public.inventory_workspace(text,integer,text,text) from public,anon,authenticated;
grant execute on function public.inventory_workspace(text,integer,text,text) to service_role;
notify pgrst,'reload schema';
