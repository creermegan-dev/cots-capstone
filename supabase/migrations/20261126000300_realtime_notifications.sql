-- Stage 3 (2026-11-26): Real-time notifications (capstone checklist I.1).
--
-- 1. Supabase Realtime publishes changes to public.notifications, so the app
--    receives new notices immediately (no refresh). Realtime applies the
--    existing notifications_read policy: people only receive their own rows.
-- 2. Notifications can be marked unread as well as read.
-- 3. Relevant Activity Log entries (audit_events) now notify the right people,
--    linking the audit trail to notifications.
begin;

-- 1. Realtime ---------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public' and tablename = 'notifications') then
    alter publication supabase_realtime add table public.notifications;
  end if;
end $$;

-- 2. Mark unread --------------------------------------------------------------
create function public.mark_notification_unread(nid uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.notifications set read_at = null
  where id = nid and recipient_id = auth.uid() and dismissed_at is null;
  if not found then
    raise exception 'Notification unavailable' using errcode = '42501';
  end if;
end $$;
revoke all on function public.mark_notification_unread(uuid) from public, anon;
grant execute on function public.mark_notification_unread(uuid) to authenticated;

-- 3. Activity Logs -> notifications ------------------------------------------
-- Creates one workflow event with a title/body and notifies each recipient.
create function cots_private.notify_people(activity text, title text, body text,
  recipients uuid[], extra jsonb default '{}'::jsonb) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  eid uuid;
  n integer;
begin
  if recipients is null or cardinality(recipients) = 0 then return 0; end if;
  insert into public.workflow_events(action, details)
  values (activity, extra || jsonb_build_object('title', title, 'body', body))
  returning id into eid;
  insert into public.notifications(recipient_id, event_id)
  select distinct r, eid from unnest(recipients) r
  where r is not null
    and exists (select 1 from public.profiles p where p.id = r and p.active);
  get diagnostics n = row_count;
  return n;
end $$;

create function cots_private.person_label(person uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(nullif(trim(p.full_name), ''), u.email::text, 'A user')
  from public.profiles p left join auth.users u on u.id = p.id
  where p.id = person
$$;

create function cots_private.role_holders(wanted text) returns uuid[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(s.user_id), '{}') from public.privileged_role_slots s
  join public.profiles p on p.id = s.user_id and p.active
  where s.role = wanted
$$;

create function cots_private.notify_from_activity() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  who text := cots_private.person_label(new.target_id);
  issuer uuid;
begin
  case new.action
    -- A new Diver registered: Experts verify field personnel.
    when 'account_registered' then
      perform cots_private.notify_people('account_registered',
        'New Diver registered',
        who || ' created an account and is waiting for field verification.',
        cots_private.role_holders('expert'),
        jsonb_build_object('record_id', new.target_id::text));
    -- An Expert verified or revoked a Diver: tell the Diver.
    when 'personnel_verified' then
      perform cots_private.notify_people('personnel_verified',
        case when (new.details->>'verified')::boolean
          then 'Field verification approved'
          else 'Field verification removed' end,
        case when (new.details->>'verified')::boolean
          then 'An Expert verified your account. You can now submit field records.'
          else 'An Expert removed your field verification. Contact the Expert for details.' end,
        array[new.target_id]);
    -- A new sign-in device was verified: security notice to the account owner.
    when 'device_trusted' then
      perform cots_private.notify_people('device_trusted',
        'New device verified',
        'Your account was signed in and verified on a new device. If this was not you, change your password.',
        array[coalesce(new.actor_id, new.target_id)]);
    -- An Administrator-created account was activated.
    when 'temporary_password_replaced' then
      select t.issued_by into issuer from cots_private.temporary_credentials t
        where t.user_id = new.target_id;
      perform cots_private.notify_people('account_activated',
        'Account activated',
        who || ' signed in and set their own password.',
        case when issuer is null then cots_private.role_holders('administrator')
          else array[issuer] end,
        jsonb_build_object('record_id', new.target_id::text));
    -- A temporary password expired unused: the Administrator can resend.
    when 'temporary_password_expired' then
      select t.issued_by into issuer from cots_private.temporary_credentials t
        where t.user_id = new.target_id;
      perform cots_private.notify_people('temporary_password_expired',
        'Temporary password expired',
        'The temporary password for ' || who || ' expired before it was used. '
          || 'Open Users and choose Resend to send new credentials.',
        case when issuer is null then cots_private.role_holders('administrator')
          else array[issuer] end,
        jsonb_build_object('record_id', new.target_id::text));
    else
      null;
  end case;
  return new;
exception when others then
  -- A notification problem must never undo the activity being logged.
  raise warning 'notify_from_activity(%) skipped: %', new.action, sqlerrm;
  return new;
end $$;

create trigger notify_from_activity after insert on public.audit_events
for each row execute function cots_private.notify_from_activity();

revoke all on function
  cots_private.notify_people(text, text, text, uuid[], jsonb),
  cots_private.person_label(uuid),
  cots_private.role_holders(text),
  cots_private.notify_from_activity()
from public, anon, authenticated;

commit;
