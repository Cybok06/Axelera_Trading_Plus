begin;
do $test$
declare admin text:='__act_admin'; agent text:='__act_agent'; leader text:='__act_leader'; other text:='__act_other';
 aid text; cid text; r jsonb;
begin
 insert into "Axelera-Trading-Plus".users(_id,username,password,role,name,account_group_id)
 select id,id,'$2b$12$YqCs6KIRx9qAP3Ks/iJsguXO8z2MD7wU.XZTHqJ45t66rJ1G2L.f6',role,id,id
 from (values(admin,'admin'),(agent,'agent'),(leader,'agent'),(other,'agent')) v(id,role);
 update "Axelera-Trading-Plus".users set manager_id=admin where _id in (agent,leader,other);
 r:=public.activation_mutation(admin,'create','__act_create',jsonb_build_object('title','Test Activation','location','Accra','activationDateTime',now()));aid:=r->>'id';
 perform public.activation_mutation(agent,'request','__act_join',jsonb_build_object('activation_id',aid));
 perform public.activation_mutation(leader,'request','__act_leader_join',jsonb_build_object('activation_id',aid));
 perform public.activation_mutation(admin,'approve','__act_approve',jsonb_build_object('activation_id',aid,'user_id',agent));
 perform public.activation_mutation(admin,'approve','__act_leader_approve',jsonb_build_object('activation_id',aid,'user_id',leader));
 perform public.activation_mutation(admin,'leader','__act_assign',jsonb_build_object('activation_id',aid,'leaderId',leader));
 perform public.activation_mutation(admin,'start','__act_start',jsonb_build_object('activation_id',aid));
 begin
  perform public.activation_mutation(other,'customer_create','__act_other_customer',jsonb_build_object('activation_id',aid,'name','Not allowed','phone_number','0200000000'));
  raise exception 'Unapproved registration accepted';
 exception when insufficient_privilege then null; end;
 r:=public.activation_mutation(agent,'customer_create','__act_customer',jsonb_build_object('activation_id',aid,'name','Activation Customer','phone_number','0200000000'));cid:=r->>'customer_id';
 r:=public.activation_workspace(leader,aid::uuid);
 if jsonb_array_length(r->'customers')<>1 then raise exception 'Leader report omitted assigned period customer'; end if;
 r:=public.activation_workspace(other,aid::uuid);
 if jsonb_array_length(r->'customers')<>0 then raise exception 'Unapproved attendee saw customer'; end if;
 begin
  perform public.activation_mutation(agent,'location','__act_nonleader_geo',jsonb_build_object('activation_id',aid,'latitude',5.6,'longitude',-0.2,'accuracy',10));
  raise exception 'Nonleader location accepted';
 exception when insufficient_privilege then null; end;
 perform public.activation_mutation(leader,'location','__act_geo',jsonb_build_object('activation_id',aid,'latitude',5.6,'longitude',-0.2,'accuracy',10));
 perform public.activation_mutation(leader,'money_taken','__act_money',jsonb_build_object('activation_id',aid,'customer_id',cid));
 r:=public.activation_workspace(agent,aid::uuid);
 if jsonb_array_length(r->'locations')<>0 then raise exception 'Leader locations exposed to member'; end if;
 perform public.activation_mutation(admin,'end','__act_end',jsonb_build_object('activation_id',aid));
 begin
  perform public.activation_mutation(agent,'customer_create','__act_closed_customer',jsonb_build_object('activation_id',aid,'name','After event','phone_number','0200000000'));
  raise exception 'Registration after end accepted';
 exception when insufficient_privilege then null; end;
 r:=public.activation_workspace(other,aid::uuid);
 if jsonb_array_length(r->'activations')<>0 then raise exception 'Unapproved attendee saw past activation'; end if;
 if has_function_privilege('authenticated','public.activation_mutation(text,text,text,jsonb)','execute') then raise exception 'Activation mutation publicly exposed'; end if;
end;
$test$;
rollback;
