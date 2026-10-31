create table "Axelera-Trading-Plus".inventory_roles (
 id text primary key, name text not null,description text not null default '',template boolean not null default false,
 permissions jsonb not null default '{}'::jsonb
);
alter table "Axelera-Trading-Plus".inventory_roles enable row level security;
revoke all on "Axelera-Trading-Plus".inventory_roles from public,anon,authenticated;
grant select,insert,update,delete on "Axelera-Trading-Plus".inventory_roles to service_role;
create view public.inventory_roles with(security_invoker=true) as select * from "Axelera-Trading-Plus".inventory_roles;
revoke all on public.inventory_roles from public,anon,authenticated;
grant select,insert,update,delete on public.inventory_roles to service_role;
alter table "Axelera-Trading-Plus".agent_todos add column due_date date,add column priority text;
create or replace view public.agent_todos with(security_invoker=true) as select * from "Axelera-Trading-Plus".agent_todos;
notify pgrst,'reload schema';
