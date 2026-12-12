-- Stage 1a (2026-11-26): Activity Logs and Audit Trail (capstone checklist I.4).
--
-- Extends the existing public.audit_events table; it does not replace it.
-- audit_events stays append-only (immutable_history triggers from
-- 20261016000200_security.sql) and readable only by a trusted, active
-- Administrator (audit_read policy). Clients still cannot insert directly:
-- every row comes from a security-definer routine or trigger.
--
-- Adds the required fields: user role, module, description, and status.
-- A BEFORE INSERT trigger fills them for every existing audit insert, so the
-- ~38 existing routines that write audit_events need no changes.
begin;

-- 1. Required log fields --------------------------------------------------
alter table public.audit_events
  add column actor_role text not null default 'system'
    check (actor_role in ('administrator','expert','diver','system')),
  add column module text not null default 'System'
    check (length(trim(module)) between 1 and 60),
  add column description text not null default ''
    check (length(description) <= 300),
  add column status text not null default 'success'
    check (status in ('success','failed','pending','approved','rejected'));

create index if not exists audit_events_created on public.audit_events(created_at desc);
create index if not exists audit_events_actor_date on public.audit_events(actor_id, created_at desc);
create index if not exists audit_events_module_date on public.audit_events(module, created_at desc);

-- 2. Classification helpers -----------------------------------------------
create function cots_private.activity_actor_role(person uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case
    when person is null then 'system'
    else coalesce(
      (select r.role from public.privileged_role_slots r where r.user_id = person),
      'diver')
  end
$$;

create function cots_private.activity_module(activity text) returns text
language sql immutable set search_path = '' as $$
  select case
    when activity in ('login','logout','device_trusted','password_changed',
                      'password_reset')
      then 'Authentication'
    when activity in ('account_registered','email_verified','initial_role_appointed',
                      'setup_completed','personnel_verified','recovery_approved',
                      'recovery_consumed','independent_administrator_recovery')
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

create function cots_private.activity_description(activity text, details jsonb)
returns text language sql immutable set search_path = '' as $$
  select left(case activity
    when 'login' then 'Signed in'
    when 'logout' then 'Signed out'
    when 'password_changed' then 'Changed account password'
    when 'password_reset' then 'Reset password through email recovery'
    when 'device_trusted' then 'Verified a new sign-in device'
    when 'account_registered' then 'Registered a new account'
    when 'email_verified' then 'Verified account email address'
    when 'initial_role_appointed' then
      'Appointed initial ' || coalesce(details->>'role','privileged') || ' account'
    when 'setup_completed' then 'Completed initial system setup'
    when 'personnel_verified' then
      'Updated personnel verification (verified: ' || coalesce(details->>'verified','?')
      || ', active: ' || coalesce(details->>'active','?') || ')'
    when 'recovery_approved' then 'Approved an account recovery request'
    when 'recovery_consumed' then 'Completed an approved account recovery'
    when 'independent_administrator_recovery' then 'Recorded independent Administrator recovery'
    when 'capture_finalized' then 'Finalized a COTS capture record'
    when 'elimination_finalized' then 'Finalized a COTS removal record'
    when 'media_verified' then 'Verified submitted photo evidence'
    when 'media_rejected' then 'Rejected submitted photo evidence'
    when 'earlier_offline_origin_pending_review' then
      'Flagged an offline submission for review'
    when 'expert_decision' then 'Recorded an Expert review decision'
    when 'assessment_recorded' then 'Recorded a site infestation assessment'
    when 'area_handover_accepted' then 'Accepted a site handover'
    when 'area_handover_to_partner' then 'Handed a site over to a partner'
    when 'site_partner_approved' then 'Approved a site partner'
    when 'site_partner_left' then 'Site partner left a site'
    else initcap(replace(activity, '_', ' '))
  end, 300)
$$;

create function cots_private.activity_status(activity text, details jsonb)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when activity = 'media_rejected' then 'rejected'
    when activity = 'media_verified' then 'approved'
    when activity = 'earlier_offline_origin_pending_review' then 'pending'
    when activity = 'expert_decision' then coalesce((
      select case when d.decision = 'reject' then 'rejected' else 'approved' end
      from public.expert_decisions d
      where d.id = case
        when details->>'decision_id' ~* '^[0-9a-f-]{36}$'
          then (details->>'decision_id')::uuid end
    ), 'success')
    else 'success'
  end
$$;

-- 3. Fill the fields on every insert ------------------------------------
create function cots_private.fill_audit_event() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- Routines that omit actor_id run as the signed-in user; cron jobs stay system.
  new.actor_id := coalesce(new.actor_id, auth.uid());
  if new.actor_id is not null
     and not exists(select 1 from public.profiles p where p.id = new.actor_id) then
    new.actor_id := null;
  end if;
  if new.actor_role = 'system' then
    new.actor_role := cots_private.activity_actor_role(new.actor_id);
  end if;
  if new.module = 'System' then
    new.module := cots_private.activity_module(new.action);
  end if;
  if new.description = '' then
    new.description := cots_private.activity_description(new.action, new.details);
  end if;
  if new.status = 'success' then
    new.status := cots_private.activity_status(new.action, new.details);
  end if;
  return new;
end $$;
create trigger fill_audit_event before insert on public.audit_events
for each row execute function cots_private.fill_audit_event();

-- 4. Backfill the new fields on existing history --------------------------
-- Only the new descriptive columns are filled; action, actor, target, details,
-- and timestamps are untouched. Append-only protection is restored at once.
alter table public.audit_events disable trigger immutable_history;
update public.audit_events e set
  actor_role = cots_private.activity_actor_role(e.actor_id),
  module = cots_private.activity_module(e.action),
  description = cots_private.activity_description(e.action, e.details),
  status = cots_private.activity_status(e.action, e.details);
alter table public.audit_events enable trigger immutable_history;

-- 5. Account registration and email verification ------------------------
create function cots_private.log_account_registered() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.audit_events(actor_id, action, target_id)
  values (new.id, 'account_registered', new.id);
  return new;
end $$;
create trigger log_account_registered after insert on public.profiles
for each row execute function cots_private.log_account_registered();

create function cots_private.log_email_verified() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.email_confirmed_at is null and new.email_confirmed_at is not null
     and exists(select 1 from public.profiles p where p.id = new.id) then
    insert into public.audit_events(actor_id, action, target_id)
    values (new.id, 'email_verified', new.id);
  end if;
  return new;
end $$;
create trigger cots_log_email_verified after update of email_confirmed_at on auth.users
for each row execute function cots_private.log_email_verified();

-- 6. App-reported activities (sign-in, sign-out, password change) --------
-- Only a fixed list of actions about the caller's own account is accepted,
-- so the app cannot forge records/approvals or log on behalf of others.
create function public.log_activity(activity text, outcome text default 'success',
  info jsonb default '{}'::jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception 'Authenticated user required' using errcode = '42501';
  end if;
  if activity not in ('login','logout','password_changed','password_reset') then
    raise exception 'Unsupported activity' using errcode = '22023';
  end if;
  if outcome not in ('success','failed') then
    raise exception 'Unsupported activity status' using errcode = '22023';
  end if;
  if info is null or jsonb_typeof(info) <> 'object' or pg_column_size(info) > 1024 then
    raise exception 'Activity details must be a small object' using errcode = '22023';
  end if;
  insert into public.audit_events(actor_id, action, target_id, details, status)
  values (auth.uid(), activity, auth.uid(), info, outcome);
end $$;

-- 7. Administrator search and filtering ----------------------------------
create function public.search_activity_logs(
  search text default null,
  role_filter text default null,
  module_filter text default null,
  status_filter text default null,
  from_time timestamptz default null,
  to_time timestamptz default null,
  max_rows integer default 50,
  skip_rows integer default 0
) returns table(
  id uuid, created_at timestamptz, actor_id uuid, actor_name text,
  actor_email text, actor_role text, action text, module text,
  description text, status text, target_id uuid, details jsonb,
  total_count bigint
)
language plpgsql stable security definer set search_path = '' as $$
declare
  pattern text := case when nullif(trim(search), '') is null then null
    else '%' || replace(replace(replace(trim(search), '\', '\\'), '%', '\%'), '_', '\_') || '%' end;
begin
  if not cots_private.has_role('administrator') then
    raise exception 'Administrator required' using errcode = '42501';
  end if;
  return query
  select e.id, e.created_at, e.actor_id,
    coalesce(nullif(trim(p.full_name), ''), case when e.actor_id is null then 'System' else 'Unnamed user' end),
    u.email::text, e.actor_role, e.action, e.module, e.description, e.status,
    e.target_id, e.details, count(*) over ()
  from public.audit_events e
  left join public.profiles p on p.id = e.actor_id
  left join auth.users u on u.id = e.actor_id
  where (nullif(role_filter, '') is null or e.actor_role = role_filter)
    and (nullif(module_filter, '') is null or e.module = module_filter)
    and (nullif(status_filter, '') is null or e.status = status_filter)
    and (from_time is null or e.created_at >= from_time)
    and (to_time is null or e.created_at < to_time)
    and (pattern is null or concat_ws(' ', p.full_name, u.email, e.action,
          e.module, e.description, e.actor_role, e.status) ilike pattern)
  order by e.created_at desc, e.id
  limit least(greatest(coalesce(max_rows, 50), 1), 200)
  offset greatest(coalesce(skip_rows, 0), 0);
end $$;

-- 8. Privileges -------------------------------------------------------------
revoke all on function
  cots_private.activity_actor_role(uuid),
  cots_private.activity_module(text),
  cots_private.activity_description(text, jsonb),
  cots_private.activity_status(text, jsonb),
  cots_private.fill_audit_event(),
  cots_private.log_account_registered(),
  cots_private.log_email_verified()
from public, anon, authenticated;
revoke all on function public.log_activity(text, text, jsonb) from public, anon;
revoke all on function public.search_activity_logs(text, text, text, text,
  timestamptz, timestamptz, integer, integer) from public, anon;
grant execute on function public.log_activity(text, text, jsonb) to authenticated;
grant execute on function public.search_activity_logs(text, text, text, text,
  timestamptz, timestamptz, integer, integer) to authenticated;

commit;
