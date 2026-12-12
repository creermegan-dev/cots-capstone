-- Auth v2.197.0 inserts the user/profile before applying custom app_metadata.
-- Observe that native UPDATE in the same Auth transaction; registration is a
-- later transaction and must never be the operation that first restricts access.
begin;

-- A server marker is discharged only by the current, durably completed native
-- issuance. Do not depend on retained Auth audit rows or credential hash changes.
create function cots_private.has_completed_temporary_password_issuance(person uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(
    select 1 from cots_private.temporary_credentials t
    join cots_private.temporary_password_witnesses w
      on w.issuance_id=t.issuance_id and w.user_id=t.user_id
    join public.audit_events a on a.id=w.audit_event_id
    where t.user_id=person and t.replaced_at is not null and t.reissue_id is null
      and w.completed_at is not null and a.action='temporary_password_replaced'
      and a.status='success' and a.actor_id=person and a.target_id=person
      and a.temporary_issuance_id=t.issuance_id
  )
$$;
revoke all on function cots_private.has_completed_temporary_password_issuance(uuid)
  from public,anon,authenticated,service_role;

-- Read-time fail-closed protection also covers ambiguous historical marked
-- accounts. No historical row is repaired, unlocked, deleted or backfilled.
-- Preserve the existing helper's owner and grants with CREATE OR REPLACE.
create or replace function cots_private.has_pending_temporary_password(person uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.profiles p where p.id=person and p.must_change_password)
    or exists(select 1 from cots_private.temporary_credentials t
              where t.user_id=person and (t.replaced_at is null or t.reissue_id is not null))
    or (exists(select 1 from auth.users u where u.id=person
               and u.raw_app_meta_data->>'cots_forced_password_setup'='true')
        and not cots_private.has_completed_temporary_password_issuance(person))
$$;

create function cots_private.restrict_admin_setup_marker_update() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  -- Only server-owned raw_app_meta_data is observed. Removing an unresolved
  -- marker must not silently unlock an orphan either. Never clear a restriction.
  if (old.raw_app_meta_data->>'cots_forced_password_setup'='true'
      or new.raw_app_meta_data->>'cots_forced_password_setup'='true')
     and not cots_private.has_completed_temporary_password_issuance(new.id) then
    update public.profiles set must_change_password=true
      where id=new.id and must_change_password is distinct from true;
  end if;
  return new;
end $$;
revoke all on function cots_private.restrict_admin_setup_marker_update()
  from public,anon,authenticated,service_role;

-- Auth already owns its user row. Take only the profile lock, after that Auth
-- lock, matching existing completion/registration ordering. Evidence reads do
-- not lock credentials or witnesses. There is no write back into auth.users,
-- no recursive profile insertion, and no new credential/event authority.
create trigger cots_restrict_admin_setup_marker_update
after update of raw_app_meta_data on auth.users
for each row
when (old.raw_app_meta_data->'cots_forced_password_setup'
      is distinct from new.raw_app_meta_data->'cots_forced_password_setup')
execute function cots_private.restrict_admin_setup_marker_update();

notify pgrst,'reload schema';
commit;
