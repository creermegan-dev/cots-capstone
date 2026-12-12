-- 2026-11-26: real account details in the Administrator's User Profile window.
-- Adds the email-confirmation time and last sign-in time from Supabase Auth
-- to the Administrator-only directory (previously the app showed fixed
-- placeholders: every user "Not verified", last login "Not available").
-- Same access rule as before: a trusted, active Administrator only.
begin;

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
  must_change_password boolean,
  email_confirmed_at timestamptz,
  last_sign_in_at timestamptz
)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not cots_private.has_role('administrator') then
    raise exception 'Administrator required' using errcode='42501';
  end if;
  return query
    select p.id,p.full_name,coalesce(u.email::text,''::text),p.phone,p.job_title,
      p.organization,p.active,p.field_verified,p.verified_by,p.verified_at,
      p.created_at,coalesce(s.role,'user'),p.must_change_password,
      u.email_confirmed_at,u.last_sign_in_at
    from public.profiles p
    join auth.users u on u.id=p.id
    left join public.privileged_role_slots s on s.user_id=p.id
    order by lower(p.full_name),p.id;
end $$;
revoke all on function public.administrator_personnel_directory() from public, anon, authenticated;
grant execute on function public.administrator_personnel_directory() to authenticated;

commit;
