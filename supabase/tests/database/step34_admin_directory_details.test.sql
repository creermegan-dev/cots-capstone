-- Synthetic local fixtures only. Real account details in the Admin directory.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, pg_temp;
select no_plan();
create function pg_temp.uid(n integer) returns uuid language sql immutable as $$
  select ('d3400000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.act(n integer) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', pg_temp.uid(n)::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', pg_temp.uid(n), 'role', 'authenticated',
    'session_id', pg_temp.uid(n+10))::text, true);
end $$;

insert into auth.users(id,email,email_confirmed_at,last_sign_in_at)
values (pg_temp.uid(1),'dir-1@example.invalid',now(),now()),
       (pg_temp.uid(2),'dir-2@example.invalid',now(),null),
       (pg_temp.uid(3),'dir-3@example.invalid',null,null);
select public.appoint_initial_role('administrator',pg_temp.uid(1));
select public.appoint_initial_role('expert',pg_temp.uid(2));
insert into cots_private.trusted_devices(id,user_id,device_hash)
select pg_temp.uid(n+20),pg_temp.uid(n),repeat(md5('dir-device-' || n),2) from generate_series(1,2) n;
insert into cots_private.trusted_sessions(session_id,user_id,device_id)
select pg_temp.uid(n+10),pg_temp.uid(n),pg_temp.uid(n+20) from generate_series(1,2) n;

select pg_temp.act(1);
set local role authenticated;
select ok((select email_confirmed_at is not null from public.administrator_personnel_directory()
  where id=pg_temp.uid(1)), 'Confirmed email is reported');
select ok((select last_sign_in_at is not null from public.administrator_personnel_directory()
  where id=pg_temp.uid(1)), 'Last sign-in is reported');
select ok((select email_confirmed_at is null from public.administrator_personnel_directory()
  where id=pg_temp.uid(3)), 'Unconfirmed email is reported as not verified');
select ok((select last_sign_in_at is null from public.administrator_personnel_directory()
  where id=pg_temp.uid(2)), 'Never signed in is reported');
reset role;

select pg_temp.act(2);
set local role authenticated;
select throws_ok($$select * from public.administrator_personnel_directory()$$,'42501',null,
  'Expert cannot read the Administrator directory');
reset role;
select ok(not has_function_privilege('anon','public.administrator_personnel_directory()','EXECUTE'),
  'Visitors cannot read the directory');
select * from finish();
rollback;
