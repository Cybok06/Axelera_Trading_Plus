-- Agent reports aggregate the complete owned dataset, independently of UI limits.
create index if not exists customers_agent_registered_idx on "Axelera-Trading-Plus".customers(agent_id,date_registered desc);

create function public.agent_reporting(p_actor text,p_start date,p_end date,p_page integer default 1)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role<>'agent' then raise exception using errcode='42501',message='Agent required'; end if;
 if p_start is null or p_end is null or p_end<p_start or p_end-p_start>3660 or p_page not between 1 and 100000 then raise exception 'Invalid report range'; end if;
 with customers as materialized (
   select c.* from "Axelera-Trading-Plus".customers c where c.agent_id=p_actor and not c.archived
 ), payments as materialized (
   select p.* from "Axelera-Trading-Plus".payments p join customers c on c._id=p.customer_id
   where p.agent_id=p_actor and p.voided_at is null
 ), sales as materialized (
   select * from payments where payment_type is distinct from 'WITHDRAWAL'
 ), period as materialized (
   select * from sales where date between p_start and p_end
 ), purchases as materialized (
   select p.* from "Axelera-Trading-Plus".customer_purchases p join customers c on c._id=p.customer_id
 ), daily as (
   select date,sum(amount) sales,count(*) payments_count,count(distinct customer_id) customers_paid
   from period group by date
 ), customer_totals as (
   select c._id customer_id,c.name,c.phone_number phone,sum(p.amount) total_sales,
     count(*) payments_count,jsonb_agg(distinct p.method) methods
   from period p join customers c on c._id=p.customer_id group by c._id,c.name,c.phone_number
 ), closures as materialized (
   select cl.*,c.name customer_name,c.phone_number,coalesce(c.metadata->>'branch',u.branch) branch from "Axelera-Trading-Plus".card_closures cl
   join customers c on c._id=cl.customer_id
 ), clock as (select (now() at time zone 'Africa/Accra')::date today)
 select jsonb_build_object(
   'total_sales',coalesce((select sum(amount) from period),0),
   'payments_count',(select count(*) from period),
   'customers_paid',(select count(distinct customer_id) from period),
   'work_days',(select count(*) from daily where payments_count>10),
   'daily',coalesce((select jsonb_agg(to_jsonb(d) order by date) from daily d),'[]'::jsonb),
   'methods',coalesce((select jsonb_agg(to_jsonb(m) order by amount desc) from
     (select coalesce(method,'Unknown') method,sum(amount) amount,count(*) count from period group by method) m),'[]'::jsonb),
   'customers',coalesce((select jsonb_agg(to_jsonb(c) order by total_sales desc,customer_id) from
     (select * from customer_totals order by total_sales desc,customer_id limit 300) c),'[]'::jsonb),
   'report',jsonb_build_object(
     'customer_count',(select count(*) from customers),
     'new_customers_count',(select count(*) from customers,clock where date_registered>=today-30),
     'total_payments',coalesce((select sum(amount) from sales),0),
     'payments_this_month',coalesce((select sum(amount) from sales,clock where date>=today-30),0),
     'total_sales',coalesce((select sum(total_price) from purchases where status<>'closed'),0),
     'total_debt',coalesce((select sum(total_price) from purchases where status<>'closed'),0),
     'today_sales',coalesce((select sum(total_price) from purchases,clock where purchase_date=today and status<>'closed'),0),
     'today_payments',coalesce((select sum(amount) from sales,clock where date=today),0),
     'active_count',(select count(*) from customers c,clock where exists(select 1 from sales p where p.customer_id=c._id and p.date>=today-14)),
     'inactive_count',(select count(*) from customers c,clock where not exists(select 1 from sales p where p.customer_id=c._id and p.date>=today-14)),
     'product_report',coalesce((select jsonb_agg(to_jsonb(p) order by count desc,name) from
       (select product_name name,count(*) count from purchases group by product_name) p),'[]'::jsonb)),
   'locations',coalesce((select jsonb_agg(to_jsonb(l) order by count desc,location) from
     (select coalesce(nullif(location,''),'Unknown') location,count(*) count from customers group by 1) l),'[]'::jsonb),
   'analysis_daily',coalesce((select jsonb_agg(to_jsonb(d) order by date) from
     (select date,sum(amount) total_payment from sales,clock where date>=today-29 and date<=today group by date) d),'[]'::jsonb),
   'closed_cards',coalesce((select jsonb_agg(to_jsonb(c) order by closed_at desc,_id) from
     (select * from closures where closed_at>=p_start and closed_at<p_end+1 order by closed_at desc,_id offset (p_page-1)*25 limit 25) c),'[]'::jsonb),
   'closure_counts',jsonb_build_object(
     'total_closed',(select count(*) from closures where closed_at>=p_start and closed_at<p_end+1),
     'closed_today',(select count(*) from closures,clock where closed_at>=today and closed_at<today+1),
     'closed_week',(select count(*) from closures,clock where closed_at>=date_trunc('week',today) and closed_at<date_trunc('week',today)+interval '7 days'),
     'closed_month',(select count(*) from closures,clock where closed_at>=date_trunc('month',today) and closed_at<date_trunc('month',today)+interval '1 month')),
   'commissions',coalesce((select jsonb_agg(to_jsonb(c) order by created_at desc,_id) from
     (select ac.*,p.product_name,p.quantity,p.total_price from "Axelera-Trading-Plus".agent_commissions ac
       join purchases p on p._id=ac.purchase_id where ac.agent_id=p_actor order by created_at desc,_id offset (p_page-1)*100 limit 100) c),'[]'::jsonb),
   'commission_total',coalesce((select sum(commission_amount) from "Axelera-Trading-Plus".agent_commissions where agent_id=p_actor and status='approved'),0)
 ) into result;
 return result;
end; $$;
revoke all on function public.agent_reporting(text,date,date,integer) from public,anon,authenticated;
grant execute on function public.agent_reporting(text,date,date,integer) to service_role;

alter table "Axelera-Trading-Plus".agent_complaints
 add column ticket_no text unique,add column channel text not null default '',
 add column sla_due timestamptz,add column date_closed timestamptz;
create function public.agent_complaint_listing(p_actor text,p_bucket text default 'open',p_status text default '',p_search text default '',p_page integer default 1)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb; needle text;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role<>'agent' then raise exception using errcode='42501',message='Agent required'; end if;
 if p_page not between 1 and 100000 or length(p_search)>200 or p_bucket not in ('open','resolved','all') then raise exception 'Invalid complaint filter'; end if;
 needle:='%'||replace(replace(replace(p_search,'\','\\'),'%','\%'),'_','\_')||'%';
 with owned as materialized (
   select a.*,coalesce(a.ticket_no,a._id) ticket_number,a.title issue_type,c.name customer_name,
     c.phone_number customer_phone,coalesce(c.metadata->>'branch',u.branch) branch
   from "Axelera-Trading-Plus".agent_complaints a left join "Axelera-Trading-Plus".customers c on c._id=a.customer_id
   where a.agent_id=p_actor
 ), filtered as (
   select * from owned where (case when p_status<>'' then status=p_status
     when p_bucket='resolved' then status in ('Resolved','Closed')
     when p_bucket='open' then status not in ('Resolved','Closed') else true end)
   and (p_search='' or ticket_number ilike needle escape '\' or customer_name ilike needle escape '\'
     or customer_phone ilike needle escape '\' or title ilike needle escape '\' or channel ilike needle escape '\')
 ) select jsonb_build_object('total',(select count(*) from filtered),
   'stats',jsonb_build_object('total',(select count(*) from owned),'open',(select count(*) from owned where status not in ('Resolved','Closed')),'resolved',(select count(*) from owned where status in ('Resolved','Closed'))),
   'items',coalesce((select jsonb_agg(to_jsonb(a) order by created_at desc,_id) from
     (select * from filtered order by created_at desc,_id offset (p_page-1)*200 limit 200) a),'[]'::jsonb)) into result;
 return result;
end; $$;
revoke all on function public.agent_complaint_listing(text,text,text,text,integer) from public,anon,authenticated;
grant execute on function public.agent_complaint_listing(text,text,text,text,integer) to service_role;

-- Status changes lock the assigned complaint and append the audit entry atomically.
create function public.agent_complaint_status(p_actor text,p_complaint text,p_status text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; item "Axelera-Trading-Plus".agent_complaints;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role<>'agent' then raise exception using errcode='42501',message='Agent required'; end if;
 if p_status not in ('Assigned','In Progress','Waiting for Customer','Resolved') then raise exception 'Status not allowed'; end if;
 select * into item from "Axelera-Trading-Plus".agent_complaints where _id=p_complaint and agent_id=p_actor for update;
 if not found then raise exception using errcode='42501',message='Complaint not assigned to you'; end if;
 if item.status<>p_status then
   update "Axelera-Trading-Plus".agent_complaints set status=p_status,updated_at=now(),
     date_closed=case when p_status='Resolved' then coalesce(date_closed,now()) else date_closed end,
     replies=replies||jsonb_build_array(jsonb_build_object('action','status','from',item.status,'to',p_status,'actor',p_actor,'at',now())) where _id=p_complaint;
 end if;
 return jsonb_build_object('ok',true,'status',p_status,'updated_at',now());
end; $$;
revoke all on function public.agent_complaint_status(text,text,text) from public,anon,authenticated;
grant execute on function public.agent_complaint_status(text,text,text) to service_role;
create function public.agent_customer_financials(p_actor text,p_customer text)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
begin
 perform "Axelera-Trading-Plus".workflow_actor(p_actor);
 if not "Axelera-Trading-Plus".can_access_customer(p_actor,p_customer) then raise exception using errcode='42501',message='Customer not accessible'; end if;
 return jsonb_build_object(
   'susu_total',coalesce((select sum(amount) from "Axelera-Trading-Plus".payments where customer_id=p_customer and voided_at is null and payment_type='SUSU'),0),
   'susu_withdrawn',coalesce((select sum(amount) from "Axelera-Trading-Plus".payments where customer_id=p_customer and voided_at is null and payment_type='WITHDRAWAL' and purchase_id is null),0),
   'penalties',coalesce((select metadata->'penalties' from "Axelera-Trading-Plus".customers where _id=p_customer),'[]'::jsonb),
   'has_penalties',coalesce((select jsonb_array_length(coalesce(metadata->'penalties','[]'::jsonb))>0 from "Axelera-Trading-Plus".customers where _id=p_customer),false));
end; $$;
create function public.agent_payment_listing(p_actor text,p_date date,p_page integer default 1)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users; result jsonb;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role not in ('agent','manager','executive','admin') then raise exception using errcode='42501',message='Access denied'; end if;
 if p_page not between 1 and 100000 or p_date is null then raise exception 'Invalid listing'; end if;
 with visible as materialized (
   select p.*,c.name customer_name from "Axelera-Trading-Plus".payments p join "Axelera-Trading-Plus".customers c on c._id=p.customer_id
   where p.voided_at is null and p.date=p_date and not c.archived and
     (c.agent_id=p_actor or (u.role='manager' and c.manager_id=p_actor) or u.role in ('executive','admin'))
 ), grouped as (
   select customer_id,customer_name,sum(amount) total_amount,count(*) payment_count,
    jsonb_agg(amount order by created_at desc,_id) amounts,
    jsonb_agg(to_jsonb(v) order by created_at desc,_id) receipt_records from visible v group by customer_id,customer_name
 ) select jsonb_build_object('total_customers',(select count(*) from grouped),
   'groups',coalesce((select jsonb_agg(to_jsonb(g) order by customer_name,customer_id) from
     (select * from grouped order by customer_name,customer_id offset (p_page-1)*30 limit 30) g),'[]'::jsonb)) into result;
 return result;
end; $$;
revoke all on function public.agent_customer_financials(text,text),public.agent_payment_listing(text,date,integer) from public,anon,authenticated;
grant execute on function public.agent_customer_financials(text,text),public.agent_payment_listing(text,date,integer) to service_role;

create function public.set_printer_access(p_actor text,p_scope text,p_target text,p_enabled boolean)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare u "Axelera-Trading-Plus".users;
begin
 u:="Axelera-Trading-Plus".workflow_actor(p_actor);
 if u.role<>'executive' then raise exception using errcode='42501',message='Executive required'; end if;
 if p_scope not in ('agent','branch') or length(trim(p_target))=0 then raise exception 'Invalid printer scope'; end if;
 if p_scope='agent' and not exists(select 1 from "Axelera-Trading-Plus".users where _id=p_target and role='agent') then raise exception 'Agent not found'; end if;
 if p_scope='branch' and not exists(select 1 from "Axelera-Trading-Plus".users where branch=p_target and role in ('agent','manager')) then raise exception 'Branch not found'; end if;
 if p_enabled is null then
   if p_scope<>'agent' then raise exception 'Only agents can inherit access'; end if;
   delete from "Axelera-Trading-Plus".printer_access where scope=p_scope and target=p_target;
 else
   insert into "Axelera-Trading-Plus".printer_access(scope,target,enabled,updated_by)
     values(p_scope,p_target,p_enabled,p_actor) on conflict(scope,target) do update
     set enabled=excluded.enabled,updated_by=p_actor,updated_at=now();
 end if;
 insert into "Axelera-Trading-Plus".activity_logs(user_id,action,details)
   values(p_actor,'printer_access.changed',jsonb_build_object('scope',p_scope,'target',p_target,'enabled',p_enabled));
 return jsonb_build_object('ok',true);
end; $$;
grant delete on "Axelera-Trading-Plus".printer_access to service_role;
revoke all on function public.set_printer_access(text,text,text,boolean) from public,anon,authenticated;
grant execute on function public.set_printer_access(text,text,text,boolean) to service_role;
notify pgrst,'reload schema';
