begin;
insert into public.legal_terms_versions(version,content_text) values ('test-draft','draft');
insert into public.legal_terms_versions(version,content_text,approved_at,effective_at,is_current) values ('test-approved','approved test fixture',now(),now(),true);
insert into public.legal_privacy_versions(version,content_text,approved_at,effective_at,is_current) values ('privacy-test','privacy fixture',now(),now(),true);
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
select set_config('request.jwt.claim.role','authenticated',true);
do $$ begin
  perform public.accept_current_terms('test-draft',repeat('0',64)); raise exception 'Draft accepted';
exception when invalid_parameter_value then null; end $$;
do $$ begin
  perform public.accept_current_terms('test-approved',repeat('0',64)); raise exception 'Wrong hash accepted';
exception when invalid_parameter_value then null; end $$;
select public.accept_current_terms(version,content_sha256) from public.legal_terms_versions where version='test-approved';
select public.accept_current_terms(version,content_sha256) from public.legal_terms_versions where version='test-approved';
do $$ declare before_time timestamptz; replay_time timestamptz; begin
  select accepted_at into before_time from public.legal_terms_acceptances;
  select public.accept_current_terms(version,content_sha256) into replay_time from public.legal_terms_versions where version='test-approved';
  if before_time is distinct from replay_time then raise exception 'Replay changed time'; end if;
  if (select count(*) from public.legal_terms_acceptances)<>1 then raise exception 'Idempotency failed'; end if;
  if (select user_id from public.legal_terms_acceptances)<>'11111111-1111-4111-8111-111111111111'::uuid then raise exception 'Wrong actor'; end if;
  begin
    update public.legal_terms_acceptances set accepted_at=now(); raise exception 'Client update accepted';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
do $$ begin if exists(select 1 from public.legal_terms_acceptances) then raise exception 'Other user evidence leaked'; end if; end $$;
reset role;
update public.legal_terms_versions set is_current=false where version='test-approved';
insert into public.legal_terms_versions(version,content_text,approved_at,effective_at,is_current) values ('test-future','future fixture',now(),now()+interval '1 day',true);
set local role authenticated;
do $$ begin
  begin perform public.accept_current_terms('test-approved',encode(sha256(convert_to('approved test fixture','UTF8')),'hex')); raise exception 'Retired version accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.accept_current_terms('test-future',encode(sha256(convert_to('future fixture','UTF8')),'hex')); raise exception 'Future version accepted'; exception when invalid_parameter_value then null; end;
  begin insert into public.legal_terms_acceptances(user_id,version,content_sha256) values ('22222222-2222-4222-8222-222222222222','test-approved',repeat('0',64)); raise exception 'Direct evidence forged'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  begin update public.legal_terms_versions set content_text='changed' where version='test-approved'; raise exception 'Version changed'; exception when check_violation then null; end;
  begin update public.legal_privacy_versions set content_text='changed' where version='privacy-test'; raise exception 'Privacy changed'; exception when check_violation then null; end;
  begin delete from public.legal_terms_acceptances; raise exception 'Evidence deleted'; exception when check_violation then null; end;
  if has_function_privilege('anon','public.accept_current_terms(text,text)','EXECUTE') or has_function_privilege('service_role','public.accept_current_terms(text,text)','EXECUTE') then raise exception 'Unexpected RPC grant'; end if;
end $$;
rollback;
