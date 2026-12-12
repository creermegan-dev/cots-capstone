-- Records email password recovery in the Activity Logs (checklist I.4).
-- The recovery screen signs in with a one-time code on a device that is not
-- verified, so the normal log_activity call is blocked by check_request.
-- log_password_reset only writes a 'password_reset' entry, only for the
-- caller's own account, and only from a session opened by a recovery code.
begin;

create function public.log_password_reset() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception 'Authenticated user required' using errcode = '42501';
  end if;
  if not exists (
    select 1 from jsonb_array_elements(
      case when jsonb_typeof(auth.jwt()->'amr') = 'array'
           then auth.jwt()->'amr' else '[]'::jsonb end) method
    where method->>'method' in ('recovery', 'otp')
  ) then
    raise exception 'Recovery session required' using errcode = '42501';
  end if;
  insert into public.audit_events(actor_id, action, target_id, details, status)
  values (auth.uid(), 'password_reset', auth.uid(),
          jsonb_build_object('method', 'email_code'), 'success');
end $$;
revoke all on function public.log_password_reset() from public, anon;
grant execute on function public.log_password_reset() to authenticated;

create or replace function cots_private.check_request() returns void
language plpgsql stable security definer set search_path = '' as $$
declare
  request_path text := coalesce(current_setting('request.path', true), '');
begin
  if coalesce(auth.jwt()->>'role', '') <> 'authenticated' then
    return;
  end if;
  if request_path like '%/rpc/register_device'
     or request_path like '%/rpc/current_session_trusted'
     or request_path like '%/rpc/log_password_reset' then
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

commit;
