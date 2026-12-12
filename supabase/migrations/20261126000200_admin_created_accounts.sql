-- Stage 2a (2026-11-26): Administrator-created accounts (capstone checklist I.2).
--
-- The admin-create-user Edge Function (service role) creates the Auth user with
-- a generated temporary password, emails it through Brevo, then calls
-- public.register_temporary_credentials(). From then on:
--   * every API request from that user is refused (password_change_required)
--     except the few calls needed to change the password;
--   * the temporary password stops working after the password is changed
--     (public.complete_password_change verifies the stored hash changed);
--   * an unused temporary password expires: a pg_cron job bans the account at
--     the Auth level until an Administrator sends new credentials.
-- Every step is written to the Activity Logs (audit_events).
begin;

-- 1. Account flag and private credential record -----------------------------
alter table public.profiles
  add column must_change_password boolean not null default false,
  add column created_by uuid references public.profiles(id);

create table cots_private.temporary_credentials (
  user_id uuid primary key references public.profiles(id) on delete restrict,
  -- Copy of auth.users.encrypted_password when the temporary password was set.
  -- Used only to prove the password has since been changed.
  password_hash text not null,
  issued_by uuid not null references public.profiles(id),
  issued_at timestamptz not null default now(),
  expires_at timestamptz not null,
  replaced_at timestamptz,
  expired_at timestamptz,
  check (expires_at > issued_at)
);
alter table cots_private.temporary_credentials enable row level security;
revoke all on cots_private.temporary_credentials from public, anon, authenticated;

create or replace function cots_private.has_pending_temporary_password(person uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists(
    select 1 from cots_private.temporary_credentials t
    where t.user_id = person and t.replaced_at is null)
$$;

-- 2. Called by the Edge Function (service role only) -------------------------
create function public.register_temporary_credentials(person uuid, creator uuid,
  valid_hours integer default 72) returns timestamptz
language plpgsql security definer set search_path = '' as $$
declare
  current_hash text;
  expires timestamptz;
  is_new boolean;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if not exists(select 1 from public.privileged_role_slots r
                where r.user_id = creator and r.role = 'administrator') then
    raise exception 'Administrator required' using errcode = '42501';
  end if;
  if exists(select 1 from public.privileged_role_slots r where r.user_id = person) then
    raise exception 'Privileged accounts cannot use temporary credentials'
      using errcode = '42501';
  end if;
  if valid_hours is null or valid_hours < 1 or valid_hours > 168 then
    raise exception 'Temporary password lifetime must be 1 to 168 hours'
      using errcode = '22023';
  end if;
  select u.encrypted_password into current_hash from auth.users u where u.id = person;
  if current_hash is null or current_hash = '' then
    raise exception 'Account has no password' using errcode = '22023';
  end if;
  expires := now() + make_interval(hours => valid_hours);
  is_new := not exists(select 1 from cots_private.temporary_credentials where user_id = person);

  insert into cots_private.temporary_credentials(user_id, password_hash, issued_by, expires_at)
  values (person, current_hash, creator, expires)
  on conflict (user_id) do update set
    password_hash = excluded.password_hash, issued_by = excluded.issued_by,
    issued_at = now(), expires_at = excluded.expires_at,
    replaced_at = null, expired_at = null;

  update public.profiles set must_change_password = true,
    created_by = coalesce(created_by, creator)
  where id = person;
  -- A resend lifts the ban placed when an earlier temporary password expired.
  update auth.users set banned_until = null where id = person;

  insert into public.audit_events(actor_id, action, target_id, details, description)
  values (creator,
    case when is_new then 'account_created_by_admin' else 'temporary_password_reissued' end,
    person,
    jsonb_build_object('expires_at', expires, 'valid_hours', valid_hours),
    case when is_new
      then 'Created an account and emailed temporary credentials'
      else 'Emailed new temporary credentials' end);
  return expires;
end $$;

-- 3. Called by the app -------------------------------------------------------
create function public.account_status() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'must_change_password', coalesce(p.must_change_password, false),
    'temporary_password_expires_at', t.expires_at,
    'temporary_password_expired',
      coalesce(t.replaced_at is null and t.expires_at <= now(), false))
  from public.profiles p
  left join cots_private.temporary_credentials t on t.user_id = p.id
  where p.id = auth.uid()
$$;

-- After the app changes the password through Supabase Auth, it calls this to
-- unlock the account. The stored hash must differ from the current one, so
-- the lock cannot be lifted without actually replacing the temporary password.
create function public.complete_password_change() returns void
language plpgsql security definer set search_path = '' as $$
declare
  t cots_private.temporary_credentials;
  current_hash text;
begin
  if auth.uid() is null then
    raise exception 'Authenticated user required' using errcode = '42501';
  end if;
  select * into t from cots_private.temporary_credentials
    where user_id = auth.uid() for update;
  if not found or t.replaced_at is not null then
    update public.profiles set must_change_password = false where id = auth.uid();
    return;
  end if;
  if t.expires_at <= now() then
    raise exception 'temporary_password_expired' using errcode = '42501',
      hint = 'Ask the Administrator to send new temporary credentials.';
  end if;
  select u.encrypted_password into current_hash from auth.users u where u.id = auth.uid();
  if current_hash is not distinct from t.password_hash then
    raise exception 'password_not_changed' using errcode = '22023',
      hint = 'Choose a new password before continuing.';
  end if;
  update cots_private.temporary_credentials set replaced_at = now()
    where user_id = auth.uid();
  update public.profiles set must_change_password = false where id = auth.uid();
  insert into public.audit_events(actor_id, action, target_id, description)
  values (auth.uid(), 'temporary_password_replaced', auth.uid(),
    'Replaced the temporary password on first sign-in');
end $$;

-- 4. Expiry: ban unused, expired temporary passwords at the Auth level -------
create function cots_private.expire_temporary_credentials() returns integer
language plpgsql security definer set search_path = '' as $$
declare
  t record;
  n integer := 0;
begin
  for t in
    select c.user_id, c.issued_by from cots_private.temporary_credentials c
    where c.replaced_at is null and c.expired_at is null and c.expires_at <= now()
    for update
  loop
    update auth.users set banned_until = 'infinity' where id = t.user_id;
    update cots_private.temporary_credentials set expired_at = now()
      where user_id = t.user_id;
    insert into public.audit_events(action, target_id, status, description)
    values ('temporary_password_expired', t.user_id, 'failed',
      'Temporary password expired before it was changed');
    n := n + 1;
  end loop;
  return n;
end $$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(j.jobid) from cron.job j
      where j.jobname = 'cots-expire-temporary-credentials';
    perform cron.schedule('cots-expire-temporary-credentials', '*/15 * * * *',
      'select cots_private.expire_temporary_credentials()');
  end if;
end $$;

-- 5. Activity Log wording for the new actions --------------------------------
create or replace function cots_private.activity_module(activity text) returns text
language sql immutable set search_path = '' as $$
  select case
    when activity in ('login','logout','device_trusted','password_changed',
                      'password_reset','temporary_password_replaced')
      then 'Authentication'
    when activity in ('account_registered','email_verified','initial_role_appointed',
                      'setup_completed','personnel_verified','recovery_approved',
                      'recovery_consumed','independent_administrator_recovery',
                      'account_created_by_admin','temporary_password_reissued',
                      'temporary_password_expired')
      then 'Accounts'
    when activity in ('capture_finalized','elimination_finalized','media_verified',
                      'media_rejected','earlier_offline_origin_pending_review')
      then 'Records'
    when activity = 'expert_decision' then 'Expert Review'
    when activity = 'assessment_recorded' then 'Site Levels'
    when activity like 'area_handover%' or activity like 'site_partner%'
      then 'Site Coverage'
    else 'System'
  end
$$;

-- 6. Request gate: until the temporary password is replaced, only the calls
--    needed to replace it are allowed. Same rules as before otherwise.
create or replace function cots_private.check_request() returns void
language plpgsql stable security definer set search_path = '' as $$
declare
  request_path text := coalesce(current_setting('request.path', true), '');
begin
  if coalesce(auth.jwt()->>'role', '') <> 'authenticated' then
    return;
  end if;
  if request_path like '%/rpc/register_device'
     or request_path like '%/rpc/current_session_trusted' then
    return;
  end if;
  if not cots_private.session_is_trusted() then
    raise exception 'device_verification_required'
      using errcode = '42501',
            hint = 'Verify this device with the code sent to your email.';
  end if;
  if cots_private.has_pending_temporary_password(auth.uid())
     and not (request_path like '%/rpc/account_status'
              or request_path like '%/rpc/complete_password_change'
              or request_path like '%/rpc/log_activity') then
    raise exception 'password_change_required'
      using errcode = '42501',
            hint = 'Change the temporary password before continuing.';
  end if;
end $$;

-- 6b. Lets the admin-create-user Edge Function confirm, with the caller's own
--     token, that the caller is the trusted, active Administrator.
create function public.is_administrator() returns boolean
language sql stable security definer set search_path = '' as $$
  select cots_private.has_role('administrator')
$$;

-- 6c. The Administrator's Users list shows accounts still waiting for their
--     first sign-in ("Pending setup"). The return type changes, so the
--     function is recreated with the same rules and permissions.
drop function public.administrator_personnel_directory();
create function public.administrator_personnel_directory()
returns table(
  id uuid,
  full_name text,
  email text,
  phone text,
  job_title text,
  organization text,
  active boolean,
  field_verified boolean,
  verified_by uuid,
  verified_at timestamptz,
  created_at timestamptz,
  account_role text,
  must_change_password boolean
)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not cots_private.has_role('administrator') then
    raise exception 'Administrator required' using errcode='42501';
  end if;
  return query
    select p.id,p.full_name,coalesce(u.email::text,''::text),p.phone,p.job_title,
      p.organization,p.active,p.field_verified,p.verified_by,p.verified_at,
      p.created_at,coalesce(s.role,'user'),p.must_change_password
    from public.profiles p
    join auth.users u on u.id=p.id
    left join public.privileged_role_slots s on s.user_id=p.id
    order by lower(p.full_name),p.id;
end $$;
revoke all on function public.administrator_personnel_directory() from public, anon, authenticated;
grant execute on function public.administrator_personnel_directory() to authenticated;

-- 7. Privileges ----------------------------------------------------------------
revoke all on function cots_private.has_pending_temporary_password(uuid),
  cots_private.expire_temporary_credentials()
  from public, anon, authenticated;
revoke all on function public.register_temporary_credentials(uuid, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.register_temporary_credentials(uuid, uuid, integer)
  to service_role;
revoke all on function public.account_status(), public.complete_password_change()
  from public, anon;
grant execute on function public.account_status(), public.complete_password_change()
  to authenticated;
revoke all on function public.is_administrator() from public, anon;
grant execute on function public.is_administrator() to authenticated;

commit;
