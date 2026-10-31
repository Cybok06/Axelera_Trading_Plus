begin;
do $test$
declare hr text:='__loans_hr'; agent text:='__loans_agent'; other_agent text:='__loans_other'; r jsonb; loan text;
begin
 insert into "Axelera-Trading-Plus".users(_id,username,password,role,name,account_group_id)
 select id,id,'$2b$12$YqCs6KIRx9qAP3Ks/iJsguXO8z2MD7wU.XZTHqJ45t66rJ1G2L.f6',role,id,id
 from (values(hr,'hr'),(agent,'agent'),(other_agent,'agent')) v(id,role);
 r:=public.staff_loan_mutation(hr,'create','__loans_create',jsonb_build_object('employee_id',agent,'manual',false,
  'kind','Loan','reason','Test','issued_date',current_date,'due_date',current_date+30,'total_cents',10025,'company_cents',25));loan:=r->>'loan_id';
 perform public.staff_loan_mutation(hr,'payment','__loans_payment',jsonb_build_object('loan_id',loan,'amount_cents',2500,'date',current_date,'method','Repayment','reference','Test receipt'));
 perform public.staff_loan_mutation(hr,'payment','__loans_payment',jsonb_build_object('loan_id',loan,'amount_cents',2500,'date',current_date,'method','Repayment','reference','Test receipt'));
 r:=public.staff_loan_workspace(agent);
 if (r#>>'{summary,remaining}')::numeric<>75 or (r#>>'{summary,principal}')::numeric<>100 then raise exception 'Loan balance or immutable principal incorrect'; end if;
 begin
  perform public.staff_loan_mutation(hr,'payment','__loans_overpayment',jsonb_build_object('loan_id',loan,'amount_cents',7600,'date',current_date,'method','Repayment','reference','Bad'));
  raise exception 'Loan overpayment accepted';
 exception when raise_exception then if sqlerrm='Loan overpayment accepted' then raise; end if; end;
 begin
  perform public.staff_loan_mutation(agent,'payment','__loans_agent_payment',jsonb_build_object('loan_id',loan,'amount_cents',100,'date',current_date,'method','Repayment','reference','Bad'));
  raise exception 'Agent modified a loan';
 exception when insufficient_privilege then null; end;
 r:=public.staff_loan_workspace(other_agent,false);
 if jsonb_array_length(r->'loans')<>0 or jsonb_array_length(r->'employees')<>0 then raise exception 'Another agent loan/personnel leaked'; end if;
 if has_function_privilege('anon','public.staff_loan_mutation(text,text,text,jsonb)','execute') then raise exception 'Loan mutation exposed'; end if;
end;
$test$;
rollback;
