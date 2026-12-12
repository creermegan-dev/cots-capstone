-- Strictly local synthetic authorization/transaction fixtures. Not proof of
-- native Auth event semantics; auth.integration.test.ts supplies that coverage.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions,pg_temp;
select no_plan();
create function pg_temp.uid(n integer) returns uuid language sql immutable as $$
  select ('d3700000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.act(n integer) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub',pg_temp.uid(n)::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.uid(n),
    'role','authenticated','session_id',pg_temp.uid(n+10),'aal','aal1')::text,true);
end $$;
create function pg_temp.service() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub','',true);
  perform set_config('request.jwt.claims','{"role":"service_role"}',true);
end $$;

insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_user_meta_data)
select pg_temp.uid(n),'phase1b-'||n||'@example.invalid',now(),'synthetic-'||n,
  jsonb_build_object('full_name','Local Phase 1B '||n) from generate_series(1,5)n;
select public.appoint_initial_role('administrator',pg_temp.uid(1));
insert into cots_private.trusted_devices(id,user_id,device_hash)
select pg_temp.uid(n+20),pg_temp.uid(n),repeat(md5('phase1b-device-'||n),2) from generate_series(1,5)n;
insert into cots_private.trusted_sessions(session_id,user_id,device_id)
select pg_temp.uid(n+10),pg_temp.uid(n),pg_temp.uid(n+20) from generate_series(1,5)n;
select pg_temp.service();
select public.register_temporary_credentials(pg_temp.uid(3),pg_temp.uid(1));
select public.register_temporary_credentials(pg_temp.uid(4),pg_temp.uid(1));
insert into auth.sessions(id,user_id,created_at,updated_at)
select pg_temp.uid(n+10),pg_temp.uid(n),clock_timestamp(),clock_timestamp() from generate_series(1,5)n;
create temp table fixture as select issuance_id from cots_private.temporary_credentials where user_id=pg_temp.uid(3);

select pg_temp.act(3);
select is(public.account_status()->>'protocol_version','2','Versioned status');
select is(public.account_status()->>'completion_state','replacement_required','Missing witness requires replacement');
select throws_ok($$select public.complete_password_change()$$,'22023','password_not_changed','Legacy RPC cannot bypass evidence');
select throws_ok($$select public.complete_temporary_password_change(pg_temp.uid(99))$$,'42501',null,'Fabricated issuance rejected');
select throws_ok($$select public.log_activity('temporary_password_replaced')$$,'22023',null,'Generic logger cannot fabricate activation');
select throws_ok($$select public.log_activity('password_reset')$$,'22023',null,'Phase 1A generic recovery bypass stays closed');
select throws_ok($$select public.log_password_reset()$$,'42501',null,'Phase 1A legacy bypass stays closed');
update auth.users set encrypted_password='synthetic-maintenance-rehash' where id=pg_temp.uid(3);
select throws_ok($$select public.complete_password_change()$$,'22023','password_not_changed','Hash inequality has no authority');
select throws_ok($$insert into public.audit_events(actor_id,action,target_id)
  values(pg_temp.uid(3),'temporary_password_replaced',pg_temp.uid(3))$$,'42501',null,'Equivalent direct audit bypass blocked');

-- Forged native-shaped events from a DBA fixture connection are not Auth.
insert into auth.audit_log_entries(id,payload,created_at) values(gen_random_uuid(),
  jsonb_build_object('action','user_updated_password','actor_id',pg_temp.uid(3)),clock_timestamp());
select is((select count(*)::int from cots_private.temporary_password_witnesses),0,'Non-Auth provenance rejected');


-- pgTAP is not visible to the native Auth login. Execute the tested SQL under
-- that restricted identity; restore the harness only to assert its exact error.
-- Both helpers are SECURITY INVOKER and disappear with this test transaction.
create function pg_temp.capture_native_error(operation_sql text) returns void
language plpgsql security invoker set search_path='' as $$
declare captured_state text:='00000'; captured_message text:='';
begin
  if session_user<>'supabase_auth_admin' or current_user<>'supabase_auth_admin' then
    raise exception 'Native fixture identity required' using errcode='P0001';
  end if;
  begin execute operation_sql;
  exception when others then
    get stacked diagnostics captured_state=returned_sqlstate, captured_message=message_text;
  end;
  perform pg_catalog.set_config('cots_fixture.native_error',jsonb_build_object(
    'state',captured_state,'message',captured_message,
    'session_user',session_user,'current_user',current_user)::text,true);
end $$;
create function pg_temp.rethrow_native_error() returns void
language plpgsql security invoker set search_path='' as $$
declare captured jsonb:=nullif(pg_catalog.current_setting('cots_fixture.native_error',true),'')::jsonb;
begin
  if captured is null or captured->>'session_user' is distinct from 'supabase_auth_admin'
     or captured->>'current_user' is distinct from 'supabase_auth_admin' then
    raise exception 'Native fixture identity not established' using errcode='P0001';
  end if;
  if captured->>'state'<>'00000' then
    raise exception using errcode=(captured->>'state'), message=(captured->>'message');
  end if;
end $$;

-- Actual Auth DB-login fixture: irrelevant and old events cannot authorize.
set local session authorization supabase_auth_admin;
insert into auth.audit_log_entries(id,payload,created_at) values(gen_random_uuid(),
  jsonb_build_object('action','user_modified','actor_id',pg_temp.uid(3)),clock_timestamp());
reset session authorization;
select is((select count(*)::int from cots_private.temporary_password_witnesses),0,'Administrator user_modified is not a witness');

set local session authorization supabase_auth_admin;
select pg_temp.capture_native_error($$insert into auth.audit_log_entries(id,payload,created_at) values(gen_random_uuid(),
  jsonb_build_object('action','user_updated_password','actor_id',pg_temp.uid(3)),clock_timestamp()-interval '1 hour')$$);
reset session authorization;
select throws_ok($$select pg_temp.rethrow_native_error()$$,
  '42501','invalid_password_replacement_event','Old event cannot authorize current issuance');
set local session authorization supabase_auth_admin;
insert into auth.audit_log_entries(id,payload,created_at) values(gen_random_uuid(),
  jsonb_build_object('action','user_updated_password','actor_id',pg_temp.uid(5)),clock_timestamp());
reset session authorization;
select is((select count(*)::int from cots_private.temporary_password_witnesses),0,'Unrelated actor has no authority over this issuance');
update auth.sessions set created_at=now()-interval '1 hour' where user_id=pg_temp.uid(3);
set local session authorization supabase_auth_admin;
select pg_temp.capture_native_error($$insert into auth.audit_log_entries(id,payload,created_at) values(gen_random_uuid(),
  jsonb_build_object('action','user_updated_password','actor_id',pg_temp.uid(3)),clock_timestamp())$$);
reset session authorization;
select throws_ok($$select pg_temp.rethrow_native_error()$$,
  '42501','current_issuance_session_required','Pre-issuance session cannot create evidence');

update auth.sessions set created_at=clock_timestamp() where user_id=pg_temp.uid(3);

-- Qualifying event fixture; witness and native event have one transaction.
savepoint before_native_event;
set local session authorization supabase_auth_admin;
insert into auth.audit_log_entries(id,payload,created_at) values(gen_random_uuid(),
  jsonb_build_object('action','user_updated_password','actor_id',pg_temp.uid(3)),clock_timestamp());
reset session authorization;
select is((select count(*)::int from cots_private.temporary_password_witnesses),1,'Native event witnesses current issuance');
rollback to savepoint before_native_event;
select is((select count(*)::int from cots_private.temporary_password_witnesses),0,'Native rollback removes witness');
set local session authorization supabase_auth_admin;
insert into auth.audit_log_entries(id,payload,created_at) values(gen_random_uuid(),
  jsonb_build_object('action','user_updated_password','actor_id',pg_temp.uid(3)),clock_timestamp());
insert into auth.audit_log_entries(id,payload,created_at) values(gen_random_uuid(),
  jsonb_build_object('action','user_updated_password','actor_id',pg_temp.uid(3)),clock_timestamp());
reset session authorization;
select is((select count(*)::int from cots_private.temporary_password_witnesses),1,'Duplicate events yield one witness');
select pg_temp.act(3);
select is(public.account_status()->>'completion_state','ready_to_complete','Restart can discover durable completion state');
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(3)),'Witness alone does not unlock');
select pg_temp.act(4);
select throws_ok($$select public.complete_temporary_password_change((select issuance_id from fixture))$$,'42501',null,'Other user cannot complete issuance');

select pg_temp.act(3);
update auth.sessions set not_after=clock_timestamp()-interval '1 second' where user_id=pg_temp.uid(3);
select throws_ok($$select public.complete_password_change()$$,'42501',null,'Expired live session rejected');
update auth.sessions set not_after=null where user_id=pg_temp.uid(3);
savepoint before_completion;
select lives_ok($$select public.complete_password_change()$$,'Completion commits profile, issuance and audit together');
select ok(not cots_private.has_pending_temporary_password(pg_temp.uid(3)),'Completed account unlocked');
rollback to savepoint before_completion;
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(3)),'Rollback preserves restriction');
select is((select count(*)::int from public.audit_events where action='temporary_password_replaced'),0,'Rollback preserves audit integrity');

-- Reissue invalidates even a genuine witness from the earlier issuance.
select pg_temp.service();
create temp table fence as select public.begin_temporary_credential_reissue(pg_temp.uid(3),pg_temp.uid(1)) id;
select throws_ok($$select public.begin_temporary_credential_reissue(pg_temp.uid(3),pg_temp.uid(1))$$,'42501',null,'Concurrent reissue fenced');
select throws_ok($$select public.register_temporary_credentials(pg_temp.uid(3),pg_temp.uid(1))$$,'42501',null,'Unfenced legacy registration cannot overwrite issuance');
select pg_temp.act(3);
select is(public.account_status()->>'completion_state','reissuing','Reissue remains restricted');
select throws_ok($$select public.complete_password_change()$$,'42501',null,'Reissue cannot race completion');
set local session authorization supabase_auth_admin;
select pg_temp.capture_native_error($$insert into auth.audit_log_entries(id,payload,created_at) values(gen_random_uuid(),
  jsonb_build_object('action','user_updated_password','actor_id',pg_temp.uid(3)),clock_timestamp())$$);
reset session authorization;
select throws_ok($$select pg_temp.rethrow_native_error()$$,
  '42501','temporary_credentials_reissuing','Native replacement during reissue rolls back');

select pg_temp.service();
select public.register_temporary_credentials_v2(pg_temp.uid(3),pg_temp.uid(1),72,(select id from fence));
select pg_temp.act(3);
select throws_ok($$select public.complete_temporary_password_change((select issuance_id from fixture))$$,'42501',null,'Old issuance rejected');
select throws_ok($$select public.complete_password_change()$$,'22023','password_not_changed','Old witness cannot authorize new issuance');
update auth.sessions set created_at=clock_timestamp() where user_id=pg_temp.uid(3);
set local session authorization supabase_auth_admin;
insert into auth.audit_log_entries(id,payload,created_at) values(gen_random_uuid(),
  jsonb_build_object('action','user_updated_password','actor_id',pg_temp.uid(3)),clock_timestamp());
reset session authorization;

-- A timely native update remains completable after the original expiry.
update cots_private.temporary_credentials t set expires_at=w.witnessed_at+interval '1 microsecond'
  from cots_private.temporary_password_witnesses w where t.user_id=pg_temp.uid(3) and w.issuance_id=t.issuance_id;
select is(cots_private.expire_temporary_credentials(),0,'Expiry must not ban a witnessed replacement');
select pg_temp.act(3);
select lives_ok($$select public.complete_password_change()$$,'Timely replacement may finish after expiry');
select lives_ok($$select public.complete_password_change()$$,'Lost-response retry is idempotent');
select is((select count(*)::int from public.audit_events where action='temporary_password_replaced' and actor_id=pg_temp.uid(3)),1,'Exactly one successful audit event');

select pg_temp.act(5);
update public.profiles set must_change_password=true where id=pg_temp.uid(5);
select throws_ok($$select public.complete_password_change()$$,'42501',null,'Missing credential record cannot clear restriction');
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(5)),'Inconsistent status fails closed');
select pg_temp.act(4);
update cots_private.temporary_credentials set issued_at=now()-interval '3 hours',expires_at=now()-interval '1 hour' where user_id=pg_temp.uid(4);
select throws_ok($$select public.complete_password_change()$$,'42501','temporary_password_expired','Expired unwitnessed credential rejected');
select ok(not has_function_privilege('authenticated','public.begin_temporary_credential_reissue(uuid,uuid)','EXECUTE'),'Caller cannot begin reissue');
select ok(not has_table_privilege('service_role','cots_private.temporary_password_witnesses','INSERT'),'REST service key cannot insert witness');
select ok(not has_function_privilege('authenticated','cots_private.witness_temporary_password_replacement()','EXECUTE'),'Witness trigger cannot be invoked as RPC');
select pg_temp.act(4);
set local role authenticated;
select is((select count(*)::int from public.profiles),0,'RLS blocks pending accounts outside pre-request hook');
reset role;
select * from finish();
rollback;
