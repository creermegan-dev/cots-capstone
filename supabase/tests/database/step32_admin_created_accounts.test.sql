-- Synthetic local fixtures only. Stage 2a administrator-created accounts (checklist I.2).
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, pg_temp;
select no_plan();
create function pg_temp.uid(n integer) returns uuid language sql immutable as $$
  select ('d3200000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.act(n integer) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', pg_temp.uid(n)::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', pg_temp.uid(n), 'role', 'authenticated',
    'session_id', pg_temp.uid(n+10))::text, true);
end $$;
create function pg_temp.as_service() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
end $$;
create function pg_temp.path(p text) returns void language plpgsql as $$
begin perform set_config('request.path', p, true); end $$;

insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_user_meta_data)
select pg_temp.uid(n),'temp-' || n || '@example.invalid',now(),'hash-' || n,
  jsonb_build_object('full_name','Temp User ' || n) from generate_series(1,4) n;
select public.appoint_initial_role('administrator',pg_temp.uid(1));
select public.appoint_initial_role('expert',pg_temp.uid(2));
insert into cots_private.trusted_devices(id,user_id,device_hash)
select pg_temp.uid(n+20),pg_temp.uid(n),repeat(md5('temp-device-' || n),2) from generate_series(1,4) n;
insert into cots_private.trusted_sessions(session_id,user_id,device_id)
select pg_temp.uid(n+10),pg_temp.uid(n),pg_temp.uid(n+20) from generate_series(1,4) n;

-- The Edge Function's caller check.
select pg_temp.act(1);
set local role authenticated;
select is(public.is_administrator(), true, 'Administrator is recognised');
reset role;
select pg_temp.act(2);
set local role authenticated;
select is(public.is_administrator(), false, 'Expert is not an Administrator');
reset role;

-- Only the service role (Edge Function) can issue temporary credentials.
select pg_temp.act(1);
set local role authenticated;
select throws_ok($$select public.register_temporary_credentials(pg_temp.uid(3), pg_temp.uid(1))$$,
  '42501', null, 'Administrator app session cannot call the service routine directly');
reset role;

select pg_temp.as_service();
set local role service_role;
select throws_ok($$select public.register_temporary_credentials(pg_temp.uid(3), pg_temp.uid(2))$$,
  '42501', null, 'Creator must be the Administrator');
select throws_ok($$select public.register_temporary_credentials(pg_temp.uid(2), pg_temp.uid(1))$$,
  '42501', null, 'Privileged accounts cannot get temporary credentials');
select lives_ok($$select public.register_temporary_credentials(pg_temp.uid(3), pg_temp.uid(1), 72)$$,
  'Service role issues temporary credentials for a Diver');
reset role;

select is((select must_change_password from public.profiles where id=pg_temp.uid(3)), true,
  'Account must change password');
select is((select created_by from public.profiles where id=pg_temp.uid(3)), pg_temp.uid(1),
  'Creator recorded');
select is((select actor_role || '/' || module || '/' || status from public.audit_events
  where action='account_created_by_admin' and target_id=pg_temp.uid(3)),
  'administrator/Accounts/success', 'Account creation is in the Activity Logs');

select pg_temp.act(1);
set local role authenticated;
select is((select must_change_password from public.administrator_personnel_directory()
  where id=pg_temp.uid(3)), true, 'Administrator sees the account as pending setup');
reset role;

insert into auth.sessions(id,user_id,created_at,updated_at)
  values(pg_temp.uid(13),pg_temp.uid(3),clock_timestamp(),clock_timestamp());
-- Until the password is changed, only the password-change calls are allowed.
select pg_temp.act(3);
select pg_temp.path('/rest/v1/captures');
select throws_ok($$select cots_private.check_request()$$, '42501', 'password_change_required',
  'Main features are locked');
select pg_temp.path('/rest/v1/rpc/account_status');
select lives_ok($$select cots_private.check_request()$$, 'Account status is allowed');
select pg_temp.path('/rest/v1/rpc/complete_password_change');
select lives_ok($$select cots_private.check_request()$$, 'Password completion is allowed');
select pg_temp.path('/rest/v1/rpc/log_activity');
select lives_ok($$select cots_private.check_request()$$, 'Activity logging is allowed');
select pg_temp.act(2);
select pg_temp.path('/rest/v1/captures');
select lives_ok($$select cots_private.check_request()$$, 'Other users are not affected');

select pg_temp.act(3);
set local role authenticated;
select is((select (public.account_status()->>'must_change_password')::boolean), true,
  'App sees the required change');
select is((select (public.account_status()->>'temporary_password_expired')::boolean), false,
  'Fresh credentials are not expired');
select throws_ok($$select public.complete_password_change()$$, '22023', 'password_not_changed',
  'Lock cannot be lifted without a new password');
select throws_ok($$update public.profiles set must_change_password=false where id=auth.uid()$$,
  '42501', null, 'User cannot clear the flag directly');
reset role;

-- Hash inequality alone must never unlock an account.
update auth.users set encrypted_password='hash-3-new' where id=pg_temp.uid(3);
select throws_ok($$select public.complete_password_change()$$,'22023','password_not_changed',
  'A maintenance or Administrator hash update is not replacement evidence');
-- Synthetic trusted native fixture, not a substitute for actual Auth integration.
insert into auth.sessions(id,user_id,created_at,updated_at)
  values(pg_temp.uid(13),pg_temp.uid(3),clock_timestamp(),clock_timestamp())
  on conflict(id) do update set created_at=clock_timestamp();
set local session authorization supabase_auth_admin;
insert into auth.audit_log_entries(id,payload,created_at)
  values(gen_random_uuid(),jsonb_build_object('action','user_updated_password',
    'actor_id',pg_temp.uid(3)::text),clock_timestamp());
reset session authorization;
select pg_temp.act(3);
set local role authenticated;
select lives_ok($$select public.complete_password_change()$$, 'New password unlocks the account');
select is((select (public.account_status()->>'must_change_password')::boolean), false,
  'Flag cleared');
reset role;
select pg_temp.path('/rest/v1/captures');
select lives_ok($$select cots_private.check_request()$$, 'Main features unlocked');
select is((select count(*)::integer from public.audit_events
  where action='temporary_password_replaced' and actor_id=pg_temp.uid(3)), 1,
  'Password replacement is logged');

-- Expiry: unused temporary passwords are banned at the Auth level.
insert into auth.sessions(id,user_id,created_at,updated_at)
  values(pg_temp.uid(14),pg_temp.uid(4),clock_timestamp(),clock_timestamp());
select pg_temp.as_service();
set local role service_role;
select public.register_temporary_credentials(pg_temp.uid(4), pg_temp.uid(1), 72);
select public.register_temporary_credentials_v2(pg_temp.uid(4),pg_temp.uid(1),1,
  public.begin_temporary_credential_reissue(pg_temp.uid(4),pg_temp.uid(1)));
reset role;
select is((select count(*)::integer from public.audit_events
  where action='temporary_password_reissued' and target_id=pg_temp.uid(4)), 1,
  'Reissue is logged separately');
update cots_private.temporary_credentials
  set issued_at=now()-interval '3 hours', expires_at=now()-interval '1 hour'
  where user_id=pg_temp.uid(4);
select is(cots_private.expire_temporary_credentials(), 1, 'Expired credentials are processed');
select is((select banned_until from auth.users where id=pg_temp.uid(4)), 'infinity'::timestamptz,
  'Expired account cannot sign in');
select is(cots_private.expire_temporary_credentials(), 0, 'Expiry runs once per credential');
select is((select status from public.audit_events where action='temporary_password_expired'),
  'failed', 'Expiry is logged as failed');
select pg_temp.act(4);
set local role authenticated;
select throws_ok($$select public.complete_password_change()$$, '42501', 'temporary_password_expired',
  'Expired temporary password cannot be completed');
reset role;

-- Resending new credentials lifts the ban.
select pg_temp.as_service();
set local role service_role;
select public.register_temporary_credentials_v2(pg_temp.uid(4),pg_temp.uid(1),72,
  public.begin_temporary_credential_reissue(pg_temp.uid(4),pg_temp.uid(1)));
reset role;
select is((select banned_until from auth.users where id=pg_temp.uid(4)), null,
  'Resend lifts the ban');

-- The private credential table is never exposed to the app.
select ok(not has_table_privilege('authenticated','cots_private.temporary_credentials','SELECT'),
  'App cannot read stored password hashes');
select ok(not has_function_privilege('authenticated',
  'public.register_temporary_credentials(uuid,uuid,integer)','EXECUTE'),
  'App cannot issue temporary credentials');
select ok(not has_function_privilege('anon','public.account_status()','EXECUTE'),
  'Visitors cannot read account status');
select * from finish();
rollback;
