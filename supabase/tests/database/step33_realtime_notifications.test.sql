-- Synthetic local fixtures only. Stage 3 real-time notifications (checklist I.1).
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, pg_temp;
select no_plan();
create function pg_temp.uid(n integer) returns uuid language sql immutable as $$
  select ('d3300000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid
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
create function pg_temp.notices(n integer, wanted text) returns integer
language sql as $$
  select count(*)::integer from public.notifications x
  join public.workflow_events e on e.id = x.event_id
  where x.recipient_id = pg_temp.uid(n) and e.action = wanted
$$;

-- Realtime publishes notifications when the publication exists.
select ok(
  not exists (select 1 from pg_publication where pubname='supabase_realtime')
  or exists (select 1 from pg_publication_tables where pubname='supabase_realtime'
             and schemaname='public' and tablename='notifications'),
  'Notifications are published to Supabase Realtime');

-- Administrator and Expert first, so they exist when Divers register.
insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_user_meta_data)
select pg_temp.uid(n),'rt-' || n || '@example.invalid',now(),'hash-' || n,
  jsonb_build_object('full_name','RT User ' || n) from generate_series(1,2) n;
select public.appoint_initial_role('administrator',pg_temp.uid(1));
select public.appoint_initial_role('expert',pg_temp.uid(2));
insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_user_meta_data)
select pg_temp.uid(n),'rt-' || n || '@example.invalid',now(),'hash-' || n,
  jsonb_build_object('full_name','RT User ' || n) from generate_series(3,4) n;
insert into cots_private.trusted_devices(id,user_id,device_hash)
select pg_temp.uid(n+20),pg_temp.uid(n),repeat(md5('rt-device-' || n),2) from generate_series(1,4) n;
insert into cots_private.trusted_sessions(session_id,user_id,device_id)
select pg_temp.uid(n+10),pg_temp.uid(n),pg_temp.uid(n+20) from generate_series(1,4) n;

-- Activity Logs -> notifications.
select is(pg_temp.notices(2, 'account_registered'), 2,
  'Expert is notified about each new Diver');
select is((select e.details->>'title' from public.notifications x
  join public.workflow_events e on e.id=x.event_id
  where x.recipient_id=pg_temp.uid(2) and e.details->>'record_id'=pg_temp.uid(3)::text),
  'New Diver registered', 'Notice has a readable title');
select is(pg_temp.notices(1, 'account_registered'), 0,
  'Administrator is not notified about registrations');

select pg_temp.act(2);
set local role authenticated;
select public.verify_personnel(pg_temp.uid(3), true, true);
reset role;
select is(pg_temp.notices(3, 'personnel_verified'), 1, 'Diver is told about verification');
select is(pg_temp.notices(4, 'personnel_verified'), 0, 'Other Divers are not told');

-- Administrator-created account activation and expiry notify the issuer.
select pg_temp.as_service();
set local role service_role;
select public.register_temporary_credentials(pg_temp.uid(4), pg_temp.uid(1), 72);
reset role;
update auth.users set encrypted_password='hash-4-new' where id=pg_temp.uid(4);
-- Synthetic native audit fixture. Real Auth integration separately verifies provenance.
insert into auth.sessions(id,user_id,created_at,updated_at)
  values(pg_temp.uid(14),pg_temp.uid(4),clock_timestamp(),clock_timestamp());
set local session authorization supabase_auth_admin;
insert into auth.audit_log_entries(id,payload,created_at)
  values(gen_random_uuid(),jsonb_build_object('action','user_updated_password',
    'actor_id',pg_temp.uid(4)::text),clock_timestamp());
reset session authorization;

select pg_temp.act(4);
set local role authenticated;
select public.complete_password_change();
reset role;
select is(pg_temp.notices(1, 'account_activated'), 1, 'Administrator is told the account was activated');

insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_user_meta_data)
values(pg_temp.uid(5),'rt-5@example.invalid',now(),'hash-5','{"full_name":"RT User 5"}');
select pg_temp.as_service();
set local role service_role;
select public.register_temporary_credentials(pg_temp.uid(5), pg_temp.uid(1), 1);
reset role;
update cots_private.temporary_credentials
  set issued_at=now()-interval '3 hours', expires_at=now()-interval '1 hour'
  where user_id=pg_temp.uid(5);
select cots_private.expire_temporary_credentials();
select is(pg_temp.notices(1, 'temporary_password_expired'), 1,
  'Administrator is told a temporary password expired');

-- Mark read / unread: own notifications only.
select pg_temp.act(3);
set local role authenticated;
select lives_ok($$select public.mark_notification_read(
  (select id from public.notifications limit 1))$$, 'Diver marks a notice read');
select is((select count(*)::integer from public.notifications where read_at is not null), 1,
  'Notice is read');
select lives_ok($$select public.mark_notification_unread(
  (select id from public.notifications limit 1))$$, 'Diver marks it unread again');
select is((select count(*)::integer from public.notifications where read_at is null), 1,
  'Notice is unread');
reset role;
select pg_temp.act(4);
set local role authenticated;
select throws_ok(format($$select public.mark_notification_unread(%L)$$,
  (select x.id from public.notifications x where x.recipient_id=pg_temp.uid(3) limit 1)),
  '42501', null, 'Cannot change another person''s notice');
reset role;
select ok(not has_function_privilege('anon','public.mark_notification_unread(uuid)','EXECUTE'),
  'Visitors cannot change notices');

-- A notification problem never blocks the logged activity.
alter table public.notifications add constraint test_block_inserts check (false) not valid;
insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
values (pg_temp.uid(6),'rt-6@example.invalid',now(),'{"full_name":"RT User 5"}');
select is((select count(*)::integer from public.profiles where id=pg_temp.uid(6)), 1,
  'Registration still succeeds when a notice cannot be created');
select * from finish();
rollback;
