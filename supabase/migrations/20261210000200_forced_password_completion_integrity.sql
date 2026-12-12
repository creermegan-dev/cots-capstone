-- Phase 1B, LOCAL ONLY. Requires native Auth database audit logging.
-- No historical event/hash comparison is accepted as replacement evidence.
begin;

alter table cots_private.temporary_credentials
  add column issuance_id uuid not null default gen_random_uuid(),
  add column evidence_after timestamptz not null default clock_timestamp(),
  add column reissue_id uuid,
  add column reissue_started_at timestamptz;
create unique index temporary_credentials_issuance on cots_private.temporary_credentials(issuance_id);

-- No credential material. A witness survives native audit retention and is
-- attached to exactly one issuance. Old witnesses remain private history.
create table cots_private.temporary_password_witnesses (
  issuance_id uuid primary key,
  user_id uuid not null references public.profiles(id) on delete restrict,
  auth_event_id uuid not null unique,
  witnessed_at timestamptz not null,
  completed_at timestamptz,
  audit_event_id uuid unique
);
alter table cots_private.temporary_password_witnesses enable row level security;
revoke all on cots_private.temporary_password_witnesses from public,anon,authenticated,service_role;

-- Fail closed even when a profile flag and the private record disagree.
create or replace function cots_private.has_pending_temporary_password(person uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.profiles p where p.id=person and p.must_change_password)
    or exists(select 1 from cots_private.temporary_credentials t
              where t.user_id=person and (t.replaced_at is null or t.reissue_id is not null))
$$;

-- Auth creation and credential registration are different transactions. Set
-- the restriction at profile insertion, using server-only app_metadata.
create function cots_private.restrict_admin_created_profile() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if exists(select 1 from auth.users u where u.id=new.id
       and u.raw_app_meta_data->>'cots_forced_password_setup'='true') then
    new.must_change_password:=true;
  end if;
  return new;
end $$;
create trigger cots_restrict_admin_created_profile before insert on public.profiles
for each row execute function cots_private.restrict_admin_created_profile();

-- Auth itself writes this table as supabase_auth_admin. REST/service callers
-- cannot manufacture witnesses by inserting an app activity event. The fixed
-- native action is emitted after UpdatePassword in the SAME Auth transaction
-- (supabase/auth v2.197.0 internal/api/user.go), never by AdminUserUpdate or a
-- bcrypt maintenance rehash. Require that exact DB login, not current_user
-- inside a SECURITY DEFINER function. Direct DBA impersonation is out of scope.
create function cots_private.witness_temporary_password_replacement() returns trigger
language plpgsql security definer set search_path='' as $$
declare person uuid; t cots_private.temporary_credentials; ts timestamptz:=clock_timestamp();
begin
  if session_user<>'supabase_auth_admin' then return new; end if;
  -- An out-of-band Administrator update must invalidate an earlier ready
  -- witness, even if that caller forgot the coordinator. Native admin events
  -- identify their target in traits.user_id; user-route metadata events do not.
  -- This deliberately fences metadata-only admin edits too: the native admin
  -- event does not disclose which fields changed. Safety precedes availability.
  if new.payload->>'action'='user_modified' and new.payload->'traits'->>'user_id' is not null then
    begin person:=(new.payload->'traits'->>'user_id')::uuid;
    exception when invalid_text_representation then return new; end;
    perform 1 from auth.users where id=person for update;
    select * into t from cots_private.temporary_credentials where user_id=person for update;
    if found and t.replaced_at is null and t.reissue_id is null then
      update cots_private.temporary_credentials set reissue_id=gen_random_uuid(),reissue_started_at=ts
        where user_id=person;
    end if;
    return new;
  end if;
  if new.payload->>'action' is distinct from 'user_updated_password' then return new; end if;
  begin person:=(new.payload->>'actor_id')::uuid;
  exception when invalid_text_representation then return new; end;
  -- Auth already locks its user before writing the audit event. Every other
  -- mutating function below uses Auth user -> credential -> profile/audit.
  perform 1 from auth.users where id=person for update;
  select * into t from cots_private.temporary_credentials where user_id=person for update;
  if not found or t.replaced_at is not null then return new; end if;
  if t.reissue_id is not null then
    raise exception 'temporary_credentials_reissuing' using errcode='42501';
  end if;
  if t.expires_at<=ts or t.expired_at is not null then
    raise exception 'temporary_password_expired' using errcode='42501';
  end if;
  if new.created_at is null or new.created_at<t.evidence_after
     or new.created_at>ts+interval '5 seconds' then
    raise exception 'invalid_password_replacement_event' using errcode='42501';
  end if;
  -- Native UpdatePassword removes other sessions, preserving its caller. A
  -- request validated before an Administrator reissue must not authorize the
  -- new issuance after that reissue revoked its session.
  if not exists(select 1 from auth.sessions s where s.user_id=person
       and s.created_at>=t.evidence_after
       and (s.not_after is null or s.not_after>ts)) then
    raise exception 'current_issuance_session_required' using errcode='42501';
  end if;
  insert into cots_private.temporary_password_witnesses(issuance_id,user_id,auth_event_id,witnessed_at)
    values(t.issuance_id,person,new.id,ts) on conflict(issuance_id) do nothing;
  return new;
end $$;
create trigger cots_witness_temporary_password_replacement after insert on auth.audit_log_entries
for each row execute function cots_private.witness_temporary_password_replacement();

-- Fence BEFORE native Administrator password replacement. An uncertain Auth
-- response leaves this fence in place. It is never released on a timer.
create function public.begin_temporary_credential_reissue(person uuid,creator uuid) returns uuid
language plpgsql security definer set search_path='' as $$
declare result uuid:=gen_random_uuid(); t cots_private.temporary_credentials;
begin
  if coalesce(auth.role(),'')<>'service_role' or not exists(
      select 1 from public.privileged_role_slots r join public.profiles p on p.id=r.user_id
      where r.user_id=creator and r.role='administrator' and p.active) then
    raise exception 'Administrator service required' using errcode='42501';
  end if;
  perform 1 from auth.users where id=person for update;
  select * into t from cots_private.temporary_credentials where user_id=person for update;
  if not found or t.replaced_at is not null or exists(
      select 1 from public.privileged_role_slots where user_id=person) then
    raise exception 'Pending nonprivileged account required' using errcode='42501';
  end if;
  if t.reissue_id is not null then
    raise exception 'temporary_credentials_reissuing' using errcode='42501';
  end if;
  update cots_private.temporary_credentials set reissue_id=result,reissue_started_at=clock_timestamp()
    where user_id=person;
  return result;
end $$;

create function public.register_temporary_credentials_v2(person uuid,creator uuid,
  valid_hours integer default 72,reissue uuid default null) returns timestamptz
language plpgsql security definer set search_path='' as $$
declare t cots_private.temporary_credentials; ts timestamptz:=clock_timestamp(); expires timestamptz; is_new boolean;
begin
  if coalesce(auth.role(),'')<>'service_role' or not exists(
      select 1 from public.privileged_role_slots r join public.profiles p on p.id=r.user_id
      where r.user_id=creator and r.role='administrator' and p.active) then
    raise exception 'Administrator service required' using errcode='42501';
  end if;
  if valid_hours is null or valid_hours<1 or valid_hours>168 then
    raise exception 'Invalid temporary credential lifetime' using errcode='22023';
  end if;
  perform 1 from auth.users where id=person for update;
  if not found or exists(select 1 from public.privileged_role_slots where user_id=person) then
    raise exception 'Nonprivileged account required' using errcode='42501';
  end if;
  select * into t from cots_private.temporary_credentials where user_id=person for update;
  is_new:=not found;
  if (not is_new and (reissue is null or t.reissue_id is distinct from reissue))
     or (is_new and reissue is not null) then
    raise exception 'Credential reissue fence required' using errcode='42501';
  end if;
  expires:=ts+make_interval(hours=>valid_hours);
  -- Legacy non-null column is retained for migration compatibility only. No
  -- new password hash is copied, read, returned, or compared by this protocol.
  insert into cots_private.temporary_credentials(user_id,password_hash,issued_by,issued_at,expires_at,evidence_after)
    values(person,'unused-native-auth-witness',creator,ts,expires,ts)
  on conflict(user_id) do update set password_hash='unused-native-auth-witness',issued_by=creator,
    issuance_id=gen_random_uuid(),issued_at=ts,expires_at=expires,evidence_after=ts,
    replaced_at=null,expired_at=null,reissue_id=null,reissue_started_at=null;
  update public.profiles set must_change_password=true,created_by=coalesce(created_by,creator) where id=person;
  update auth.users set banned_until=null where id=person;
  insert into public.audit_events(actor_id,action,target_id,details,description)
    values(creator,case when is_new then 'account_created_by_admin' else 'temporary_password_reissued' end,
      person,jsonb_build_object('expires_at',expires,'valid_hours',valid_hours),
      case when is_new then 'Created an account and emailed temporary credentials' else 'Emailed new temporary credentials' end);
  return expires;
end $$;

-- Old admin endpoints cannot reset the issuance after an unfenced Auth update.
create or replace function public.register_temporary_credentials(person uuid,creator uuid,
  valid_hours integer default 72) returns timestamptz
language plpgsql security definer set search_path='' as $$
begin
  return public.register_temporary_credentials_v2(person,creator,valid_hours,null);
end $$;

create or replace function public.account_status() returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('protocol_version',2,
    'must_change_password',cots_private.has_pending_temporary_password(p.id),
    'issuance_id',t.issuance_id,'temporary_password_expires_at',t.expires_at,
    'temporary_password_expired',coalesce(t.replaced_at is null and w.issuance_id is null and t.expires_at<=now(),false),
    'completion_state',case
      when t.reissue_id is not null then 'reissuing'
      when not cots_private.has_pending_temporary_password(p.id) then 'completed'
      when t.issuance_id is null then 'unknown'
      when w.issuance_id is not null then 'ready_to_complete'
      when t.expires_at<=now() or t.expired_at is not null then 'expired'
      else 'replacement_required' end)
  from public.profiles p left join cots_private.temporary_credentials t on t.user_id=p.id
  left join cots_private.temporary_password_witnesses w on w.issuance_id=t.issuance_id and w.user_id=p.id
  where p.id=auth.uid() and p.active
$$;

alter table public.audit_events add column temporary_issuance_id uuid;
create unique index audit_temporary_issuance on public.audit_events(temporary_issuance_id)
  where temporary_issuance_id is not null;
create function cots_private.require_temporary_password_witness() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.action<>'temporary_password_replaced' then return new; end if;
  if new.temporary_issuance_id is null or new.status<>'success'
     or new.actor_id is distinct from new.target_id or not exists(
       select 1 from cots_private.temporary_password_witnesses w
       join cots_private.temporary_credentials t on t.issuance_id=w.issuance_id
       where w.issuance_id=new.temporary_issuance_id and w.user_id=new.actor_id
         and t.user_id=w.user_id and t.reissue_id is null and t.replaced_at is not null
         and w.completed_at is null and w.audit_event_id is null) then
    raise exception 'Native password replacement witness required' using errcode='42501';
  end if;
  return new;
end $$;
create trigger cots_require_temporary_password_witness before insert on public.audit_events
for each row execute function cots_private.require_temporary_password_witness();

create function public.complete_temporary_password_change(issuance uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare person uuid:=auth.uid(); t cots_private.temporary_credentials;
  w cots_private.temporary_password_witnesses; event_id uuid;
begin
  if person is null or coalesce(auth.role(),'')<>'authenticated'
     or not cots_private.session_is_trusted() then
    raise exception 'Trusted authenticated session required' using errcode='42501';
  end if;
  perform 1 from auth.users where id=person for update;
  if not exists(select 1 from auth.sessions s where s.user_id=person
       and s.id::text=auth.jwt()->>'session_id' and (s.not_after is null or s.not_after>clock_timestamp()))
     or not exists(select 1 from public.profiles where id=person and active)
     or exists(select 1 from public.privileged_role_slots where user_id=person) then
    raise exception 'Active nonprivileged session required' using errcode='42501';
  end if;
  if exists(select 1 from auth.mfa_factors f where f.user_id=person and f.status='verified')
     and coalesce(auth.jwt()->>'aal','')<>'aal2' then
    raise exception 'MFA verification required' using errcode='42501';
  end if;
  select * into t from cots_private.temporary_credentials where user_id=person for update;
  if not found or issuance is null or t.issuance_id is distinct from issuance then
    raise exception 'Current credential issuance required' using errcode='42501';
  end if;
  if t.reissue_id is not null then
    raise exception 'temporary_credentials_reissuing' using errcode='42501';
  end if;
  select * into w from cots_private.temporary_password_witnesses
    where issuance_id=t.issuance_id and user_id=person for update;
  if not found then
    if t.expires_at<=clock_timestamp() or t.expired_at is not null then
      raise exception 'temporary_password_expired' using errcode='42501';
    end if;
    raise exception 'password_not_changed' using errcode='22023';
  end if;
  if w.witnessed_at<t.evidence_after or w.witnessed_at>=t.expires_at then
    raise exception 'Invalid replacement witness' using errcode='42501';
  end if;
  if w.completed_at is not null and t.replaced_at is not null and w.audit_event_id is not null then
    return public.account_status();
  end if;
  if t.replaced_at is not null or w.completed_at is not null then
    raise exception 'Inconsistent account completion' using errcode='42501';
  end if;
  update cots_private.temporary_credentials set replaced_at=clock_timestamp() where user_id=person;
  update public.profiles set must_change_password=false where id=person;
  insert into public.audit_events(actor_id,action,target_id,description,temporary_issuance_id)
    values(person,'temporary_password_replaced',person,
      'Replaced the temporary password on first sign-in',t.issuance_id) returning id into event_id;
  update cots_private.temporary_password_witnesses set completed_at=clock_timestamp(),audit_event_id=event_id
    where issuance_id=t.issuance_id;
  return public.account_status();
end $$;

create or replace function public.complete_password_change() returns void
language plpgsql security definer set search_path='' as $$
declare issuance uuid;
begin
  select issuance_id into issuance from cots_private.temporary_credentials where user_id=auth.uid();
  perform public.complete_temporary_password_change(issuance);
end $$;

-- Select candidates WITHOUT locking credential rows, then lock Auth first.
-- A committed, timely witness prevents banning users awaiting RPC completion.
create or replace function cots_private.expire_temporary_credentials() returns integer
language plpgsql security definer set search_path='' as $$
declare candidate record; t cots_private.temporary_credentials; n integer:=0;
begin
  for candidate in select user_id from cots_private.temporary_credentials
    where replaced_at is null and expired_at is null and expires_at<=clock_timestamp() order by user_id
  loop
    perform 1 from auth.users where id=candidate.user_id for update;
    select * into t from cots_private.temporary_credentials where user_id=candidate.user_id for update;
    if t.replaced_at is not null or t.expired_at is not null or t.reissue_id is not null
       or t.expires_at>clock_timestamp() or exists(select 1 from cots_private.temporary_password_witnesses w
          where w.issuance_id=t.issuance_id and w.user_id=t.user_id) then continue; end if;
    update auth.users set banned_until='infinity' where id=t.user_id;
    update cots_private.temporary_credentials set expired_at=clock_timestamp() where user_id=t.user_id;
    insert into public.audit_events(action,target_id,status,description)
      values('temporary_password_expired',t.user_id,'failed','Temporary password expired before it was changed');
    n:=n+1;
  end loop;
  return n;
end $$;

create or replace function cots_private.check_request() returns void
language plpgsql stable security definer set search_path='' as $$
declare route text:=regexp_replace(coalesce(current_setting('request.path',true),''),'^.*/','');
begin
  if coalesce(auth.jwt()->>'role','')<>'authenticated' then return; end if;
  if route in ('register_device','current_session_trusted','log_password_reset') then return; end if;
  if not cots_private.session_is_trusted() then
    raise exception 'device_verification_required' using errcode='42501';
  end if;
  if cots_private.has_pending_temporary_password(auth.uid()) and route not in
      ('account_status','complete_password_change','complete_temporary_password_change','log_activity') then
    raise exception 'password_change_required' using errcode='42501';
  end if;
end $$;

-- PostgREST's pre-request gate does not cover Realtime/Storage. Restrictive
-- policies compose with existing ownership/role/device rules; no rule is opened.
create function public.account_setup_complete() returns boolean
language sql stable security definer set search_path='' as $$
  select auth.uid() is not null and exists(select 1 from public.profiles where id=auth.uid() and active)
    and not cots_private.has_pending_temporary_password(auth.uid())
$$;
revoke all on function public.account_setup_complete() from public,anon;
grant execute on function public.account_setup_complete() to authenticated;
do $$ declare r record; begin
  for r in select c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relkind='r' and c.relrowsecurity
  loop
    execute format('create policy cots_completed_account_required on public.%I as restrictive for all to authenticated using ((select public.account_setup_complete())) with check ((select public.account_setup_complete()))',r.relname);
  end loop;
  if to_regclass('storage.objects') is not null then
    execute 'create policy cots_completed_account_required on storage.objects as restrictive for all to authenticated using ((select public.account_setup_complete())) with check ((select public.account_setup_complete()))';
  end if;
end $$;

revoke all on function cots_private.restrict_admin_created_profile(),
  cots_private.witness_temporary_password_replacement(),cots_private.require_temporary_password_witness()
  from public,anon,authenticated,service_role;
revoke all on function public.begin_temporary_credential_reissue(uuid,uuid),
  public.register_temporary_credentials_v2(uuid,uuid,integer,uuid) from public,anon,authenticated;
grant execute on function public.begin_temporary_credential_reissue(uuid,uuid),
  public.register_temporary_credentials_v2(uuid,uuid,integer,uuid) to service_role;
revoke all on function public.complete_temporary_password_change(uuid) from public,anon,service_role;
grant execute on function public.complete_temporary_password_change(uuid) to authenticated;
notify pgrst,'reload schema';
commit;
