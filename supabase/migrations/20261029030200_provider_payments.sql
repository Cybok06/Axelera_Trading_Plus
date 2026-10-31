create table "Axelera-Trading-Plus".paystack_attempts (
    reference text primary key,
    actor_id text not null,
    customer_id text not null references "Axelera-Trading-Plus".customers(_id),
    purchase_id text references "Axelera-Trading-Plus".customer_purchases(_id),
    amount numeric(18,2) not null check(amount>0),
    amount_pesewas bigint not null check(amount_pesewas>0),
    request_key text not null,
    payment_type text not null check(payment_type in ('PRODUCT','SUSU')),
    status text not null default 'pending',
    payment_id text unique references "Axelera-Trading-Plus".payments(_id),
    created_at timestamptz not null default now(),
    unique(actor_id,request_key)
);
create index paystack_customer_idx on "Axelera-Trading-Plus".paystack_attempts(customer_id);
create index paystack_purchase_idx on "Axelera-Trading-Plus".paystack_attempts(purchase_id);
alter table "Axelera-Trading-Plus".paystack_attempts enable row level security;
revoke all on "Axelera-Trading-Plus".paystack_attempts from public,anon,authenticated;
grant select,insert,update on "Axelera-Trading-Plus".paystack_attempts to service_role;
create view public.paystack_attempts with(security_invoker=true) as select * from "Axelera-Trading-Plus".paystack_attempts;
revoke all on public.paystack_attempts from public,anon,authenticated;
grant select,insert,update on public.paystack_attempts to service_role;

create function public.finalize_provider_payment(p_reference text,p_verified jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare a "Axelera-Trading-Plus".paystack_attempts; c "Axelera-Trading-Plus".customers; purchase "Axelera-Trading-Plus".customer_purchases;
 id text:=substr(replace(gen_random_uuid()::text,'-',''),1,24);
begin
 select * into a from "Axelera-Trading-Plus".paystack_attempts where reference=p_reference for update;
 if not found then raise exception 'Payment request not found'; end if;
 if p_verified->>'reference' is distinct from a.reference or p_verified->>'status' is distinct from 'success'
    or (p_verified->>'amount')::bigint is distinct from a.amount_pesewas or p_verified->>'currency' is distinct from 'GHS'
    or p_verified->>'channel' is distinct from 'mobile_money' then raise exception 'Provider verification does not match payment request'; end if;
 if a.payment_id is not null then return jsonb_build_object('ok',true,'status','success','payment_id',a.payment_id,'customer_id',a.customer_id); end if;
 select * into c from "Axelera-Trading-Plus".customers where _id=a.customer_id for update;
 select * into purchase from "Axelera-Trading-Plus".customer_purchases where _id=a.purchase_id;
 insert into "Axelera-Trading-Plus".payments(_id,customer_id,agent_id,manager_id,date,payment_type,amount,purchase_id,product_index,product_name,method,recorded_by_agent_id,paystack_reference,metadata)
 values(id,c._id,c.agent_id,c.manager_id,(now() at time zone 'Africa/Accra')::date,a.payment_type,a.amount,purchase._id,purchase.product_index,purchase.product_name,'MoMo',a.actor_id,a.reference,jsonb_build_object('provider_id',p_verified->'id'));
 -- Direct company MoMo payments never credit the agent's cash ledger.
 update "Axelera-Trading-Plus".paystack_attempts set payment_id=id,status='completed' where reference=a.reference;
 update "Axelera-Trading-Plus".customers set lead_stage='customer',lead_converted_at=coalesce(lead_converted_at,now()),archived=false where _id=c._id;
 if purchase._id is not null then
   update "Axelera-Trading-Plus".customer_purchases set status='completed' where _id=purchase._id
      and total_price<=(select coalesce(sum(case when payment_type='WITHDRAWAL' then -amount else amount end),0) from "Axelera-Trading-Plus".payments where purchase_id=purchase._id and voided_at is null);
 end if;
 insert into "Axelera-Trading-Plus".activity_logs(user_id,action,details) values(a.actor_id,'momo_payment_verified',jsonb_build_object('payment_id',id,'reference',a.reference));
 return jsonb_build_object('ok',true,'status','success','payment_id',id,'customer_id',c._id);
end; $$;
revoke all on function public.finalize_provider_payment(text,jsonb) from public,anon,authenticated;
grant execute on function public.finalize_provider_payment(text,jsonb) to service_role;
notify pgrst,'reload schema';
