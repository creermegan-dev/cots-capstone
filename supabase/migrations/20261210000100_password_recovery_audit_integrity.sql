-- Phase 1A. Forward-only: no deployed migration or historical audit row changes.
begin;

create table cots_private.password_recovery_receipts (
  receipt_key text primary key check (receipt_key ~ '^[0-9a-f]{64}$'),
  email_key text not null,
  user_id uuid references public.profiles(id),
  state text not null default 'issuing' check (state in
    ('issuing','issued','verifying','verified','updating','confirmed','completed','uncertain','cancelled')),
  otp_mac text,
  attempts integer not null default 0 check (attempts between 0 and 5),
  session_id uuid, -- Deliberately no FK: Auth must remain free to delete sessions.
  verification_id uuid,
  operation_id uuid unique,
  before_fingerprint bytea,
  confirmed_at timestamptz,
  audit_event_id uuid unique references public.audit_events(id),
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null default clock_timestamp() + interval '10 minutes'
);
create index password_recovery_email on cots_private.password_recovery_receipts(email_key);
create table cots_private.password_recovery_limits (
  bucket text primary key,
  window_start timestamptz not null,
  used integer not null,
  last_request timestamptz not null
);
alter table cots_private.password_recovery_receipts enable row level security;
alter table cots_private.password_recovery_limits enable row level security;
revoke all on cots_private.password_recovery_receipts,
  cots_private.password_recovery_limits from public, anon, authenticated, service_role;

-- A new nullable provenance column leaves every historical row untouched.
alter table public.audit_events add column recovery_operation_id uuid;
create unique index audit_verified_recovery_operation on public.audit_events(recovery_operation_id)
  where recovery_operation_id is not null;

create function cots_private.finalize_confirmed_recovery(key text) returns boolean
language plpgsql security definer set search_path='' as $$
declare r cots_private.password_recovery_receipts; eid uuid;
begin
  select * into r from cots_private.password_recovery_receipts where receipt_key=key for update;
  if not found then return false; end if;
  if r.state='completed' then return true; end if;
  if r.state<>'confirmed' then return false; end if;
  insert into public.audit_events(actor_id,action,target_id,details,status,recovery_operation_id)
    values(r.user_id,'password_reset',r.user_id,
      jsonb_build_object('method','email_code','recovery_operation_id',r.operation_id),'success',r.operation_id)
    returning id into eid;
  update cots_private.password_recovery_receipts set state='completed',audit_event_id=eid where receipt_key=key;
  return true;
end $$;
revoke all on function cots_private.finalize_confirmed_recovery(text) from public,anon,authenticated,service_role;

-- Backend only. Never returns passwords, credential fingerprints, codes or tokens.
create function public.recovery_receipt(action text, receipt_key text,
  payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  r cots_private.password_recovery_receipts;
  b cots_private.password_recovery_limits;
  k text;
  n integer;
  person uuid;
  sid uuid;
  op uuid;
  eid uuid;
  current_fingerprint bytea;
  ts timestamptz := clock_timestamp();
begin
  if coalesce(auth.role(),'') <> 'service_role' then
    raise exception 'Backend required' using errcode='42501';
  end if;
  if receipt_key is null or receipt_key !~ '^[0-9a-f]{64}$'
     or payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'Invalid recovery request' using errcode='22023';
  end if;

  if action = 'request' then
    if coalesce(payload->>'email_key','') !~ '^[0-9a-f]{64}$'
       or coalesce(payload->>'ip_key','') !~ '^[0-9a-f]{64}$' then
      raise exception 'Invalid recovery request' using errcode='22023';
    end if;
    -- Same lock order everywhere; limits are durable across workers.
    foreach k in array array['global', 'ip:' || (payload->>'ip_key'), 'email:' || (payload->>'email_key')] loop
      perform pg_advisory_xact_lock(hashtextextended(k,0));
      select * into b from cots_private.password_recovery_limits l where l.bucket=k for update;
      n := case when k='global' then 100 when k like 'ip:%' then 30 else 5 end;
      if found and b.window_start > ts - interval '1 hour' and
         (b.used >= n or (k like 'email:%' and b.last_request > ts - interval '60 seconds')) then
        return jsonb_build_object('ok',false);
      end if;
      insert into cots_private.password_recovery_limits as l values(k,ts,1,ts)
      on conflict(bucket) do update set
        used=case when l.window_start <= ts-interval '1 hour' then 1 else l.used+1 end,
        window_start=case when l.window_start <= ts-interval '1 hour' then ts else l.window_start end,
        last_request=ts;
    end loop;
    if exists(select 1 from cots_private.password_recovery_receipts x
      where x.email_key=payload->>'email_key' and x.state in ('updating','confirmed','uncertain')
        and x.expires_at > ts) then return jsonb_build_object('ok',false); end if;
    update cots_private.password_recovery_receipts x set state='cancelled',otp_mac=null
      where x.email_key=payload->>'email_key' and x.state in ('issuing','issued','verifying','verified');
    insert into cots_private.password_recovery_receipts(receipt_key,email_key)
      values(receipt_key,payload->>'email_key');
    -- No audit history is deleted; retain completed receipts for deduplication.
    delete from cots_private.password_recovery_limits where last_request < ts-interval '2 days';
    delete from cots_private.password_recovery_receipts
      where expires_at < ts-interval '7 days' and state in ('issuing','issued','verifying','verified','cancelled');
    return jsonb_build_object('ok',true);
  end if;

  select * into r from cots_private.password_recovery_receipts x
    where x.receipt_key=recovery_receipt.receipt_key for update;
  if not found then return jsonb_build_object('ok',false); end if;

  if action = 'subject' then
    -- Exact lookup, service only. generateLink is never used for signup.
    select u.id into person from auth.users u join public.profiles p on p.id=u.id
      where lower(u.email)=lower(payload->>'email') and p.active
        and u.deleted_at is null and (u.banned_until is null or u.banned_until <= ts);
    return jsonb_build_object('ok',person is not null,'user_id',person);
  end if;
  if action = 'issue' and r.state='issuing' and r.expires_at>ts then
    person := (payload->>'user_id')::uuid;
    if coalesce(payload->>'otp_mac','') !~ '^[0-9a-f]{64}$'
       or not exists(select 1 from public.profiles p where p.id=person and p.active) then
      return jsonb_build_object('ok',false);
    end if;
    update cots_private.password_recovery_receipts x set user_id=person,otp_mac=payload->>'otp_mac'
      where x.receipt_key=r.receipt_key;
    return jsonb_build_object('ok',true);
  end if;
  if action = 'sent' and r.state='issuing' and r.otp_mac is not null and r.expires_at>ts then
    update cots_private.password_recovery_receipts x set state='issued' where x.receipt_key=r.receipt_key;
    return jsonb_build_object('ok',true);
  end if;
  if action = 'verify' and r.state='issued' and r.expires_at>ts and r.attempts<5 then
    -- Return failures instead of throwing: attempt increments must commit.
    update cots_private.password_recovery_receipts x set attempts=attempts+1 where x.receipt_key=r.receipt_key;
    if r.otp_mac is distinct from payload->>'otp_mac' then return jsonb_build_object('ok',false); end if;
    op := gen_random_uuid();
    update cots_private.password_recovery_receipts x set state='verifying',verification_id=op
      where x.receipt_key=r.receipt_key;
    return jsonb_build_object('ok',true,'user_id',r.user_id,'verification_id',op,'expires_at',r.expires_at);
  end if;
  if action = 'bind' and r.state='verifying' and r.expires_at>ts
     and r.verification_id=(payload->>'verification_id')::uuid then
    sid := (payload->>'session_id')::uuid;
    if r.user_id is distinct from (payload->>'user_id')::uuid or not exists(
      select 1 from auth.sessions s where s.id=sid and s.user_id=r.user_id
        and (s.not_after is null or s.not_after>ts)) then return jsonb_build_object('ok',false); end if;
    update cots_private.password_recovery_receipts x set state='verified',session_id=sid,otp_mac=null
      where x.receipt_key=r.receipt_key;
    return jsonb_build_object('ok',true);
  end if;
  if action = 'cancel' and r.state in ('issuing','issued','verifying','verified') then
    update cots_private.password_recovery_receipts x set state='cancelled',otp_mac=null
      where x.receipt_key=r.receipt_key;
    return jsonb_build_object('ok',true);
  end if;

  -- Every subsequent operation is bound to the server-verified session.
  if r.user_id is distinct from (payload->>'user_id')::uuid
     or r.session_id is distinct from (payload->>'session_id')::uuid
     or r.session_id is null then return jsonb_build_object('ok',false); end if;
  if action='status' then
    return jsonb_build_object('ok',true,'state',r.state,'operation_id',r.operation_id);
  end if;
  if action='claim' and r.state='verified' and r.expires_at>ts then
    if not exists(select 1 from auth.sessions s join public.profiles p on p.id=s.user_id
      where s.id=r.session_id and s.user_id=r.user_id and p.active
        and (s.not_after is null or s.not_after>ts)) then return jsonb_build_object('ok',false); end if;
    -- Confirmed email recovery can also replace a cleared/unconfirmed password.
    -- An existing user with no credential has a valid empty baseline; completion
    -- still requires native Auth success and a new non-empty credential.
    select sha256(convert_to(coalesce(u.encrypted_password,''),'UTF8')) into current_fingerprint
      from auth.users u where u.id=r.user_id;
    if current_fingerprint is null then return jsonb_build_object('ok',false); end if;
    op := gen_random_uuid();
    update cots_private.password_recovery_receipts x set state='updating',operation_id=op,
      before_fingerprint=current_fingerprint where x.receipt_key=r.receipt_key;
    return jsonb_build_object('ok',true,'operation_id',op);
  end if;
  if r.operation_id is distinct from (payload->>'operation_id')::uuid or r.operation_id is null then
    return jsonb_build_object('ok',false);
  end if;
  if action='failed' and r.state='updating' then
    update cots_private.password_recovery_receipts x set state='verified',operation_id=null,before_fingerprint=null
      where x.receipt_key=r.receipt_key;
    return jsonb_build_object('ok',true);
  end if;
  if action='uncertain' and r.state='updating' then
    update cots_private.password_recovery_receipts x set state='uncertain',before_fingerprint=null
      where x.receipt_key=r.receipt_key;
    return jsonb_build_object('ok',true);
  end if;
  if action='confirm' and r.state='updating' then
    -- Called ONLY after this worker observed native Auth's successful response.
    -- Never infer confirmation by polling a changed hash after a timeout/crash.
    select sha256(convert_to(u.encrypted_password,'UTF8')) into current_fingerprint
      from auth.users u where u.id=r.user_id and coalesce(u.encrypted_password,'')<>'';
    if current_fingerprint is null or current_fingerprint=r.before_fingerprint then
      return jsonb_build_object('ok',false);
    end if;
    update cots_private.password_recovery_receipts x set state='confirmed',confirmed_at=ts,before_fingerprint=null
      where x.receipt_key=r.receipt_key;
    return jsonb_build_object('ok',true);
  end if;
  if action='confirm' and r.state in ('confirmed','completed') then return jsonb_build_object('ok',true); end if;
  if action='finalize' and r.state='completed' then return jsonb_build_object('ok',true); end if;
  if action='finalize' and r.state='confirmed' then
    return jsonb_build_object('ok',cots_private.finalize_confirmed_recovery(r.receipt_key));
  end if;
  return jsonb_build_object('ok',false);
end $$;
revoke all on function public.recovery_receipt(text,text,jsonb) from public,anon,authenticated;
grant execute on function public.recovery_receipt(text,text,jsonb) to service_role;

-- Defense in depth against equivalent inserts through other audit entry points.
create function cots_private.require_verified_password_reset() returns trigger
language plpgsql security definer set search_path='' as $$
declare r cots_private.password_recovery_receipts;
begin
  if new.action <> 'password_reset' then return new; end if;
  select * into r from cots_private.password_recovery_receipts x
    where x.operation_id::text=new.details->>'recovery_operation_id' for update;
  if not found or r.state<>'confirmed' or r.confirmed_at is null or r.audit_event_id is not null
     or new.recovery_operation_id is distinct from r.operation_id
     or new.actor_id is distinct from r.user_id or new.target_id is distinct from r.user_id
     or new.status is distinct from 'success'
     or new.details is distinct from jsonb_build_object('method','email_code','recovery_operation_id',r.operation_id) then
    raise exception 'Verified recovery completion required' using errcode='42501';
  end if;
  return new;
end $$;
revoke all on function cots_private.require_verified_password_reset() from public,anon,authenticated,service_role;
create trigger cots_require_verified_password_reset before insert on public.audit_events
for each row execute function cots_private.require_verified_password_reset();

-- Durable outbox: only acknowledged Auth successes are reconciled. Interrupted
-- 'updating' and 'uncertain' requests are NEVER inferred successful by this job.
create function cots_private.drain_recovery_audit_outbox() returns integer
language plpgsql security definer set search_path='' as $$
declare item record; n integer:=0;
begin
  for item in select receipt_key from cots_private.password_recovery_receipts
    where state='confirmed' order by confirmed_at limit 100 for update skip locked
  loop
    if cots_private.finalize_confirmed_recovery(item.receipt_key) then n:=n+1; end if;
  end loop;
  return n;
end $$;
revoke all on function cots_private.drain_recovery_audit_outbox() from public,anon,authenticated,service_role;
do $$ begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    perform cron.schedule('cots-recovery-audit-outbox','* * * * *',
      'select cots_private.drain_recovery_audit_outbox()');
  end if;
end $$;

create or replace function public.log_password_reset() returns void
language plpgsql security definer set search_path='' as $$
begin
  raise exception 'Verified recovery endpoint required' using errcode='42501';
end $$;

create or replace function public.log_activity(activity text, outcome text default 'success',
  info jsonb default '{}'::jsonb) returns void
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Authenticated user required' using errcode='42501'; end if;
  if activity is null or activity not in ('login','logout','password_changed') then
    raise exception 'Unsupported activity' using errcode='22023';
  end if;
  if outcome is null or outcome not in ('success','failed') then
    raise exception 'Unsupported activity status' using errcode='22023';
  end if;
  if info is null or jsonb_typeof(info)<>'object' or pg_column_size(info)>1024 then
    raise exception 'Activity details must be a small object' using errcode='22023';
  end if;
  -- Existing Flutter callers supply only a fixed platform name. Do not provide
  -- a generic channel for credentials or nested fabricated event descriptions.
  if (info - 'platform') <> '{}'::jsonb or
     (info ? 'platform' and coalesce(info->>'platform','') not in
       ('android','ios','windows','macOS','linux','fuchsia')) then
    raise exception 'Unsupported activity details' using errcode='22023';
  end if;
  insert into public.audit_events(actor_id,action,target_id,details,status)
  values(auth.uid(),activity,auth.uid(),info,outcome);
end $$;
commit;
