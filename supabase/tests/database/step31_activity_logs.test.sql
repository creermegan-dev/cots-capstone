-- Synthetic local fixtures only. Stage 1a activity logs (checklist I.4).
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, pg_temp;
select no_plan();
create function pg_temp.uid(n integer) returns uuid language sql immutable as $$
  select ('d3100000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.act(n integer) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', pg_temp.uid(n)::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', pg_temp.uid(n), 'role', 'authenticated',
    'session_id', pg_temp.uid(n+10))::text, true);
end $$;

insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
select pg_temp.uid(n),'logs-' || n || '@example.invalid',now(),
  jsonb_build_object('full_name','Log User ' || n) from generate_series(1,3) n;
insert into auth.users(id,email,email_confirmed_at)
values(pg_temp.uid(4),'logs-4@example.invalid',null);
select public.appoint_initial_role('administrator',pg_temp.uid(1));
select public.appoint_initial_role('expert',pg_temp.uid(2));
insert into cots_private.trusted_devices(id,user_id,device_hash)
select pg_temp.uid(n+20),pg_temp.uid(n),repeat(md5('logs-device-' || n),2) from generate_series(1,3) n;
insert into cots_private.trusted_sessions(session_id,user_id,device_id)
select pg_temp.uid(n+10),pg_temp.uid(n),pg_temp.uid(n+20) from generate_series(1,3) n;

-- Registration and email verification are recorded automatically.
select is((select count(*)::integer from public.audit_events
  where action='account_registered' and target_id=pg_temp.uid(3)),1,'Registration is logged');
select is((select module from public.audit_events
  where action='account_registered' and target_id=pg_temp.uid(3)),'Accounts','Registration module');
select is((select actor_role from public.audit_events
  where action='account_registered' and target_id=pg_temp.uid(3)),'diver','Registration role');
update auth.users set email_confirmed_at=now() where id=pg_temp.uid(4);
select is((select count(*)::integer from public.audit_events
  where action='email_verified' and target_id=pg_temp.uid(4)),1,'Email verification is logged');

-- Existing routines get role, module, description, and status filled in.
select is((select actor_role from public.audit_events where action='initial_role_appointed'
  and target_id=pg_temp.uid(1)),'system','Setup without a signed-in user is a system action');
select is((select description from public.audit_events where action='initial_role_appointed'
  and target_id=pg_temp.uid(1)),'Appointed initial administrator account','Readable description');

-- App-reported sign-in.
select pg_temp.act(3);
set local role authenticated;
select lives_ok($$select public.log_activity('login','success','{"platform":"android"}')$$,
  'Diver can log own sign-in');
select throws_ok($$select public.log_activity('capture_finalized')$$,'22023',null,
  'App cannot forge record activities');
select throws_ok($$select public.log_activity('login','approved')$$,'22023',null,
  'App cannot set review statuses');
select throws_ok($$select * from public.search_activity_logs()$$,'42501',null,
  'Diver cannot read activity logs');
select is((select count(*)::integer from public.audit_events),0,'Diver cannot select audit rows');
reset role;
select is((select actor_role || '/' || module || '/' || description || '/' || status
  from public.audit_events where action='login' and actor_id=pg_temp.uid(3)),
  'diver/Authentication/Signed in/success','Sign-in row has required fields');

select pg_temp.act(2);
set local role authenticated;
select lives_ok($$select public.log_activity('logout')$$,'Expert can log own sign-out');
select throws_ok($$select * from public.search_activity_logs()$$,'42501',null,
  'Expert cannot read activity logs');
reset role;
select is((select actor_role from public.audit_events where action='logout'),'expert',
  'Expert role recorded');

-- Administrator search and filters.
select pg_temp.act(1);
set local role authenticated;
select ok((select count(*) from public.search_activity_logs()) >= 6,'Admin can list logs');
select is((select count(*)::integer from public.search_activity_logs(module_filter=>'Authentication')),2,
  'Module filter');
select is((select count(*)::integer from public.search_activity_logs(role_filter=>'expert')),1,
  'Role filter');
select is((select actor_name from public.search_activity_logs(search=>'signed in')),'Log User 3',
  'Text search includes user name');
select is((select count(*)::integer from public.search_activity_logs(search=>'100%')),0,
  'Search wildcards are treated as text');
select is((select count(*)::integer from public.search_activity_logs(
  from_time=>now()+interval '1 day')),0,'Date filter');
select throws_ok($$update public.audit_events set description='forged'$$,'42501',null,
  'Admin cannot edit logs');
select throws_ok($$delete from public.audit_events$$,'42501',null,'Admin cannot delete logs');
reset role;
select throws_ok($$update public.audit_events set description='forged'$$,'23514',null,
  'Logs stay append-only even for the database owner');

-- Untrusted Administrator session.
select pg_temp.act(1);
delete from cots_private.trusted_sessions where session_id=pg_temp.uid(11);
set local role authenticated;
select throws_ok($$select * from public.search_activity_logs()$$,'42501',null,
  'Untrusted Admin cannot read logs');
reset role;
select ok(not has_function_privilege('anon','public.log_activity(text,text,jsonb)','EXECUTE'),
  'Visitors cannot write logs');
select * from finish();
rollback;
