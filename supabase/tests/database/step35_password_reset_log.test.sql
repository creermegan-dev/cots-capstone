-- Synthetic local fixtures only. Phase 1A disables the legacy audit writer.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, pg_temp;
select no_plan();

insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
values('d3500000-0000-4000-8000-000000000001','reset-1@example.invalid',now(),
  '{"full_name":"Reset User"}');

create function pg_temp.act(method text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub','d3500000-0000-4000-8000-000000000001',true);
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub','d3500000-0000-4000-8000-000000000001','role','authenticated',
    'session_id','d3500000-0000-4000-8000-000000000099',
    'amr', jsonb_build_array(jsonb_build_object('method',method,'timestamp',1)))::text, true);
  perform set_config('request.path','/rest/v1/rpc/log_password_reset',true);
end $$;

select pg_temp.act('recovery');
select lives_ok($$ select cots_private.check_request() $$,
  'Unverified recovery session may reach log_password_reset');
set local role authenticated;
select throws_ok($$ select public.log_password_reset() $$, '42501',
  'Verified recovery endpoint required', 'An AMR claim alone cannot fabricate a reset');
reset role;
select is((select count(*)::integer from public.audit_events
  where action='password_reset' and actor_id='d3500000-0000-4000-8000-000000000001'),
  0, 'Legacy caller cannot insert a password reset entry');
select pg_temp.act('otp');
set local role authenticated;
select throws_ok($$ select public.log_password_reset() $$, '42501',
  'Verified recovery endpoint required', 'Generic OTP cannot fabricate a reset');
reset role;

select pg_temp.act('password');
set local role authenticated;
select throws_ok($$ select public.log_password_reset() $$, '42501',
  'Verified recovery endpoint required', 'A password sign-in cannot fake a reset entry');
reset role;
set local role anon;
select throws_ok($$ select public.log_password_reset() $$, '42501', null,
  'Anonymous callers cannot log a reset');
reset role;

select pg_temp.act('recovery');
select set_config('request.path','/rest/v1/rpc/log_activity',true);
select throws_ok($$ select cots_private.check_request() $$, '42501',
  'device_verification_required', 'Other calls still need a verified device');

select * from finish();
rollback;
