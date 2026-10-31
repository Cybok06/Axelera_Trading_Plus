alter table "Axelera-Trading-Plus".users
    add column if not exists agent_approval_status text not null default 'approved',
    add column if not exists agent_approved_by text,
    add column if not exists agent_approved_at timestamptz;

notify pgrst, 'reload schema';
