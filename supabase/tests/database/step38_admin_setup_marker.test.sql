-- Synthetic SQL covers authorization and transaction boundaries. The companion
-- provisioning_restriction.integration.test.ts verifies the real Auth API path.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions,pg_temp;
select no_plan();
create function pg_temp.uid(n integer) returns uuid language sql immutable as $$
  select ('d3800000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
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
select pg_temp.uid(n),'marker-'||n||'@example.invalid',now(),'synthetic-'||n,
  jsonb_build_object('full_name','Local marker fixture '||n) from generate_series(1,6)n;
select public.appoint_initial_role('administrator',pg_temp.uid(1));
select ok(not cots_private.has_pending_temporary_password(pg_temp.uid(2)),'Normal profile starts unrestricted');

-- Model the exact native order, including the restricted native DB identity.
set local session authorization supabase_auth_admin;
update auth.users set raw_app_meta_data=jsonb_build_object('cots_forced_password_setup',true)
  where id=pg_temp.uid(2);
reset session authorization;
select ok((select must_change_password from public.profiles where id=pg_temp.uid(2)),'Delayed native marker restricts the profile');
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(2)),'Missing credential stays restricted');
select is((select count(*)::int from cots_private.temporary_credentials where user_id=pg_temp.uid(2)),0,'Marker does not fabricate an issuance');
create temp table registration_baseline as
  select count(*)::int as audits from public.audit_events where target_id=pg_temp.uid(2);
select pg_temp.service();
select throws_ok($$select public.register_temporary_credentials_v2(pg_temp.uid(2),pg_temp.uid(1),0)$$,
  '22023',null,'Registration failure remains a genuine validation error');
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(2)),'Failed registration cannot unlock');
select is((select count(*)::int from public.audit_events where target_id=pg_temp.uid(2)),
  (select audits from registration_baseline),'Failed registration adds no audit beyond original account registration');
select is((select count(*)::int from public.audit_events where target_id=pg_temp.uid(2)
  and action='account_created_by_admin'),0,'Failed registration creates no Administrator-provisioning success audit');
select pg_temp.act(2);
select is(public.account_status()->>'completion_state','unknown','Missing issuance is unknown, never completed');
select is(public.account_status()->>'must_change_password','true','Status remains restricted without issuance');
select ok(not public.account_setup_complete(),'Shared authorization predicate fails closed');

insert into cots_private.trusted_devices(id,user_id,device_hash)
select pg_temp.uid(n+20),pg_temp.uid(n),repeat(md5('marker-device-'||n),2) from generate_series(2,4)n;
insert into cots_private.trusted_sessions(session_id,user_id,device_id)
select pg_temp.uid(n+10),pg_temp.uid(n),pg_temp.uid(n+20) from generate_series(2,4)n;
insert into auth.sessions(id,user_id,created_at,updated_at)
select pg_temp.uid(n+10),pg_temp.uid(n),clock_timestamp(),clock_timestamp() from generate_series(2,4)n;
set local role authenticated;
select is((select count(*)::int from public.profiles),0,'Restricted role cannot read protected profiles');
select throws_ok($$update public.profiles set must_change_password=false where id=pg_temp.uid(2)$$,
  '42501',null,'Client cannot clear server-owned restriction');
select throws_ok($$select public.complete_password_change()$$,'42501',null,'Missing issuance cannot complete');
reset role;

-- User metadata is deliberately ignored, even with misleading field names.
set local session authorization supabase_auth_admin;
update auth.users set raw_user_meta_data='{"cots_forced_password_setup":false,"must_change_password":false}'
  where id=pg_temp.uid(2);
update auth.users set raw_user_meta_data='{"cots_forced_password_setup":true,"must_change_password":true}'
  where id=pg_temp.uid(3);
reset session authorization;
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(2)),'User metadata cannot clear restriction');
select ok(not cots_private.has_pending_temporary_password(pg_temp.uid(3)),'User metadata cannot activate server restriction');
select ok(not (select must_change_password from public.profiles where id=pg_temp.uid(3)),'Normal self-registration unchanged');

-- Historical ambiguous fixture: simulate a pre-fix stored flag, without repair.
update public.profiles set must_change_password=false where id=pg_temp.uid(2);
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(2)),'Historical marked orphan fails closed at read time');
select ok(not (select must_change_password from public.profiles where id=pg_temp.uid(2)),'Reading status does not repair historical rows');
set local session authorization supabase_auth_admin;
update auth.users set raw_app_meta_data='{}' where id=pg_temp.uid(2);
reset session authorization;
select ok((select must_change_password from public.profiles where id=pg_temp.uid(2)),'Removing unresolved server marker preserves restriction');
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(2)),'Server marker removal alone cannot unlock');

-- Transaction rollback cannot leave either half of a new marker committed.
savepoint marker_rollback;
set local session authorization supabase_auth_admin;
update auth.users set raw_app_meta_data='{"cots_forced_password_setup":true}' where id=pg_temp.uid(4);
reset session authorization;
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(4)),'Marker and restriction visible in native transaction');
rollback to savepoint marker_rollback;
select ok(not cots_private.has_pending_temporary_password(pg_temp.uid(4)),'Rollback removes marker and restriction together');

-- Complete a real current-issuance witness fixture through the existing RPC.
update auth.users set raw_app_meta_data='{"cots_forced_password_setup":true}' where id=pg_temp.uid(4);
select pg_temp.service();
select lives_ok($$select public.register_temporary_credentials_v2(pg_temp.uid(4),pg_temp.uid(1),72)$$,'Normal administrator registration succeeds');
update auth.sessions set created_at=clock_timestamp() where user_id=pg_temp.uid(4);
set local session authorization supabase_auth_admin;
insert into auth.audit_log_entries(id,payload,created_at) values(gen_random_uuid(),
  jsonb_build_object('action','user_updated_password','actor_id',pg_temp.uid(4)),clock_timestamp());
reset session authorization;
select pg_temp.act(4);
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(4)),'Native witness alone does not unlock');
select lives_ok($$select public.complete_password_change()$$,'Mandatory completion still succeeds');
select ok(cots_private.has_completed_temporary_password_issuance(pg_temp.uid(4)),'Completed issuance is bound to native witness and success audit');
select ok(not cots_private.has_pending_temporary_password(pg_temp.uid(4)),'Genuinely completed marked account unlocked');
select lives_ok($$select public.complete_password_change()$$,'Completion retry remains idempotent');
select is((select count(*)::int from public.audit_events where actor_id=pg_temp.uid(4) and action='temporary_password_replaced'),1,'Exactly one completion audit');
set local session authorization supabase_auth_admin;
update auth.users set raw_app_meta_data=raw_app_meta_data||'{"unrelated":"update"}' where id=pg_temp.uid(4);
update auth.users set raw_app_meta_data=raw_app_meta_data||'{"cots_forced_password_setup":true}' where id=pg_temp.uid(4);
update auth.users set raw_app_meta_data=raw_app_meta_data-'cots_forced_password_setup' where id=pg_temp.uid(4);
update auth.users set raw_app_meta_data=raw_app_meta_data||'{"cots_forced_password_setup":true}' where id=pg_temp.uid(4);
reset session authorization;
select ok(not cots_private.has_pending_temporary_password(pg_temp.uid(4)),'Unrelated/repeated/reintroduced metadata cannot relock completed account');
select ok(not (select must_change_password from public.profiles where id=pg_temp.uid(4)),'Completed stored profile remains unlocked');

savepoint missing_completion_evidence;
delete from cots_private.temporary_password_witnesses where user_id=pg_temp.uid(4);
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(4)),'Marked replaced record without witness fails closed');
rollback to savepoint missing_completion_evidence;
savepoint missing_issuance;
delete from cots_private.temporary_credentials where user_id=pg_temp.uid(4);
select ok(cots_private.has_pending_temporary_password(pg_temp.uid(4)),'Marked completed history without current issuance fails closed');
select is(public.account_status()->>'completion_state','unknown','Missing current issuance cannot report completed');
rollback to savepoint missing_issuance;
select ok(not cots_private.has_pending_temporary_password(pg_temp.uid(4)),'Restoring intact fixture evidence restores valid completion');

select ok(not has_function_privilege('authenticated','cots_private.restrict_admin_setup_marker_update()','EXECUTE'),'Client cannot invoke marker trigger');
select ok(not has_function_privilege('service_role','cots_private.has_completed_temporary_password_issuance(uuid)','EXECUTE'),'Service API cannot invoke private completion evidence helper');
select is((select prosecdef from pg_proc where oid='cots_private.restrict_admin_setup_marker_update()'::regprocedure),true,'Trigger runs with owner privileges');
select ok((select proconfig @> array['search_path=""'] from pg_proc where oid='cots_private.restrict_admin_setup_marker_update()'::regprocedure),'Trigger search path is fixed and empty');
select * from finish();
rollback;
