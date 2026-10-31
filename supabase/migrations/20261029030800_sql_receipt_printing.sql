create table "Axelera-Trading-Plus".printer_access (
 scope text not null check(scope in ('agent','branch')),target text not null,enabled boolean not null,
 updated_by text,updated_at timestamptz not null default now(),primary key(scope,target)
);
create table "Axelera-Trading-Plus".receipt_prints (
 payment_id text not null references "Axelera-Trading-Plus".payments(_id),
 format text not null check(format in ('short','full')),actor_id text not null,
 token_hash bytea not null,status text not null default 'printing' check(status in ('printing','printed','uncertain')),
 claimed_at timestamptz not null default now(),printed_at timestamptz,
 primary key(payment_id,format)
);
alter table "Axelera-Trading-Plus".printer_access enable row level security;
alter table "Axelera-Trading-Plus".receipt_prints enable row level security;
revoke all on "Axelera-Trading-Plus".printer_access,"Axelera-Trading-Plus".receipt_prints from public,anon,authenticated;
grant select,insert,update on "Axelera-Trading-Plus".printer_access,"Axelera-Trading-Plus".receipt_prints to service_role;
create view public.printer_access with(security_invoker=true) as select * from "Axelera-Trading-Plus".printer_access;
create view public.receipt_print_status with(security_invoker=true) as
select payment_id,format,status,claimed_at,printed_at from "Axelera-Trading-Plus".receipt_prints;
revoke all on public.printer_access,public.receipt_print_status from public,anon,authenticated;
grant select,insert,update on public.printer_access to service_role;
grant select on public.receipt_print_status to service_role;
create function public.printer_enabled(p_actor text) returns boolean language sql stable security invoker set search_path='' as $$
select coalesce((select enabled from "Axelera-Trading-Plus".printer_access where scope='agent' and target=u._id),
 (select enabled from "Axelera-Trading-Plus".printer_access where scope='branch' and target=u.branch),false)
from "Axelera-Trading-Plus".users u where u._id=p_actor and u.role='agent';
$$;
create function public.receipt_print_action(p_actor text,p_payment text,p_format text,p_action text,p_token text,p_outcome text default null)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare payment "Axelera-Trading-Plus".payments; receipt "Axelera-Trading-Plus".receipt_prints;
begin
 perform "Axelera-Trading-Plus".workflow_actor(p_actor);
 select * into payment from "Axelera-Trading-Plus".payments where _id=p_payment and recorded_by_agent_id=p_actor for update;
 if not found then raise exception using errcode='42501',message='Payment owner required'; end if;
 if p_format not in ('short','full') or length(p_token)<32 then raise exception 'Invalid print claim'; end if;
 if p_action='claim' then
   if public.printer_enabled(p_actor) is distinct from true then raise exception using errcode='42501',message='Printer access is required'; end if;
   insert into "Axelera-Trading-Plus".receipt_prints(payment_id,format,actor_id,token_hash)
     values(p_payment,p_format,p_actor,sha256(convert_to(p_token,'UTF8')));
 elsif p_action='finish' then
   if p_outcome not in ('printed','uncertain') then raise exception 'Invalid print outcome'; end if;
   select * into receipt from "Axelera-Trading-Plus".receipt_prints where payment_id=p_payment and format=p_format and actor_id=p_actor and token_hash=sha256(convert_to(p_token,'UTF8')) for update;
   if not found then raise exception using errcode='42501',message='Print token is not valid'; end if;
   if receipt.status<>'printed' then
     update "Axelera-Trading-Plus".receipt_prints set status=p_outcome,printed_at=case when p_outcome='printed' then now() else null end where payment_id=p_payment and format=p_format;
   end if;
 else raise exception 'Invalid print action'; end if;
 return jsonb_build_object('ok',true,'payment_id',p_payment);
end; $$;
revoke all on function public.printer_enabled(text),public.receipt_print_action(text,text,text,text,text,text) from public,anon,authenticated;
grant execute on function public.printer_enabled(text),public.receipt_print_action(text,text,text,text,text,text) to service_role;
notify pgrst,'reload schema';
