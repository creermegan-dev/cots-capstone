-- LOCAL fixtures only. Never run via --linked or against hosted databases.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions,pg_temp;
select no_plan();
create function pg_temp.uid(n integer) returns uuid language sql as $$
  select ('d3600000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.claims(wanted text, n integer default 1) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub',case when wanted='authenticated' then pg_temp.uid(n)::text else '' end,true);
  perform set_config('request.jwt.claims',jsonb_build_object('role',wanted,'sub',pg_temp.uid(n),
    'session_id',pg_temp.uid(n+10),'amr',jsonb_build_array(jsonb_build_object('method','otp')))::text,true);
end $$;
insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_user_meta_data)
select pg_temp.uid(n),'phase1a-'||n||'@example.invalid',now(),'fixture-original-hash-'||n,
  '{"full_name":"Recovery fixture"}'::jsonb from generate_series(1,3)n;
insert into auth.sessions(id,user_id,created_at,updated_at)
select pg_temp.uid(n+10),pg_temp.uid(n),now(),now() from generate_series(1,3)n;

-- Untrusted clients cannot inspect private material, attest success, or mint receipts.
select ok(not has_table_privilege('authenticated','cots_private.password_recovery_receipts','SELECT'),'Receipts are private');
select ok(not has_table_privilege('service_role','cots_private.password_recovery_receipts','SELECT'),'Backend uses narrow routines, not direct receipt reads');
select ok(not has_function_privilege('authenticated','public.recovery_receipt(text,text,jsonb)','EXECUTE'),'Clients cannot mint proof');
select ok(not has_function_privilege('anon','public.recovery_receipt(text,text,jsonb)','EXECUTE'),'Anonymous cannot attest');
select pg_temp.claims('authenticated');
set local role authenticated;
select throws_ok($$select public.recovery_receipt('request',repeat('a',64),'{}')$$,'42501',null,'OTP session cannot mint a receipt');
select throws_ok($$select public.log_password_reset()$$,'42501',null,'Legacy RPC always refuses fabrication');
select throws_ok($$select public.log_activity('password_reset')$$,'22023','Unsupported activity','General RPC cannot bypass recovery proof');
select throws_ok($$select public.log_activity('password_reset','failed')$$,'22023','Unsupported activity','No alternate outcome bypass');
select throws_ok($$select public.log_activity('login','success','{"action":"password_reset","password":"synthetic"}')$$,
  '22023','Unsupported activity details','Nested event and credential details are not accepted');
select throws_ok($$insert into public.audit_events(actor_id,action)values(auth.uid(),'password_reset')$$,'42501',null,'Direct client insert denied');
reset role;
select throws_ok($$insert into public.audit_events(actor_id,action,target_id)values(pg_temp.uid(1),'password_reset',pg_temp.uid(1))$$,
  '42501','Verified recovery completion required','Even an owner insert needs a confirmed operation');

select pg_temp.claims('service_role');
set local role service_role;
select is((public.recovery_receipt('request',repeat('a',64),jsonb_build_object('email_key',repeat('e',64),'ip_key',repeat('f',64)))->>'ok')::boolean,true,'Issuance permitted');
select is((public.recovery_receipt('request',repeat('b',64),jsonb_build_object('email_key',repeat('e',64),'ip_key',repeat('f',64)))->>'ok')::boolean,false,'Server cooldown prevents rapid resend');
select public.recovery_receipt('issue',repeat('a',64),jsonb_build_object('user_id',pg_temp.uid(1),'otp_mac',repeat('1',64)));
select public.recovery_receipt('sent',repeat('a',64));
select is((public.recovery_receipt('verify',repeat('a',64),jsonb_build_object('otp_mac',repeat('0',64)))->>'ok')::boolean,false,'Wrong code denied');
reset role;
select is((select attempts from cots_private.password_recovery_receipts where receipt_key=repeat('a',64)),1,'Wrong attempts commit');
set local role service_role;
select public.recovery_receipt('verify',repeat('a',64),jsonb_build_object('otp_mac',repeat('1',64)));
reset role;
-- Bind only an existing session owned by the receipt subject, never JWT AMR alone.
create function pg_temp.bind(n integer) returns jsonb language sql as $$
  select public.recovery_receipt('bind',repeat('a',64),jsonb_build_object(
    'verification_id',(select verification_id from cots_private.password_recovery_receipts where receipt_key=repeat('a',64)),
    'user_id',pg_temp.uid(n),'session_id',pg_temp.uid(n+10)))
$$;
-- Owner invokes the service-authenticated routine so the test can build private fixtures.
select is((pg_temp.bind(2)->>'ok')::boolean,false,'Foreign user/session rejected');
select is((pg_temp.bind(1)->>'ok')::boolean,true,'Verified server receipt binds native OTP session');
select is((public.recovery_receipt('status',repeat('a',64),jsonb_build_object('user_id',pg_temp.uid(2),'session_id',pg_temp.uid(12)))->>'ok')::boolean,false,'Foreign status denied');
create function pg_temp.op(action text) returns jsonb language sql as $$
  select public.recovery_receipt(action,repeat('a',64),jsonb_build_object('user_id',pg_temp.uid(1),'session_id',pg_temp.uid(11),
    'operation_id',(select operation_id from cots_private.password_recovery_receipts where receipt_key=repeat('a',64))))
$$;
select is((pg_temp.op('finalize')->>'ok')::boolean,false,'Verification alone cannot log success');
select is((pg_temp.op('claim')->>'ok')::boolean,true,'One update operation claimed');
select is((pg_temp.op('claim')->>'ok')::boolean,false,'Concurrent/duplicate claim denied');
select is((public.recovery_receipt('confirm',repeat('a',64),jsonb_build_object('user_id',pg_temp.uid(1),
  'session_id',pg_temp.uid(11),'operation_id',pg_temp.uid(99)))->>'ok')::boolean,false,'Wrong operation cannot attest success');
select is((pg_temp.op('confirm')->>'ok')::boolean,false,'Missing password change cannot be confirmed');
-- An unrelated credential update does not automatically mark this receipt complete.
update auth.users set encrypted_password='fixture-unrelated-change' where id=pg_temp.uid(1);
select is((pg_temp.op('finalize')->>'ok')::boolean,false,'Changed hash alone is not sufficient evidence');
select is(cots_private.drain_recovery_audit_outbox(),0,'Outbox never infers interrupted work successful');
select is((select count(*)::integer from public.audit_events where action='password_reset'),0,'No fabricated successes');
-- Backend attestation follows observed Auth success (the HTTP boundary is tested separately).
select is((pg_temp.op('confirm')->>'ok')::boolean,true,'Backend acknowledgment plus real changed credential confirms');
select is(cots_private.drain_recovery_audit_outbox(),1,'Confirmed outbox drains');
select is(cots_private.drain_recovery_audit_outbox(),0,'Outbox is idempotent');
select is((pg_temp.op('finalize')->>'ok')::boolean,true,'Completion retry returns recorded result');
select is((select count(*)::integer from public.audit_events where action='password_reset'),1,'Exactly one reset event');
select is((select module from public.audit_events where action='password_reset'),'Authentication','Existing classification preserved');
select is((select actor_id from public.audit_events where action='password_reset'),pg_temp.uid(1),'Actor derived from verified subject');
select throws_ok($$update public.audit_events set description='changed' where action='password_reset'$$,'23514',null,'Audit history remains immutable');

-- Attempts, expiration and resend invalidation are authoritative database rules.
insert into cots_private.password_recovery_receipts(receipt_key,email_key,state,user_id,otp_mac,attempts)
values(repeat('b',64),repeat('b',64),'issued',pg_temp.uid(2),repeat('2',64),5),
      (repeat('c',64),repeat('c',64),'issued',pg_temp.uid(3),repeat('3',64),0);
update cots_private.password_recovery_receipts set expires_at=now()-interval '1 second' where receipt_key=repeat('c',64);
select is((public.recovery_receipt('verify',repeat('b',64),jsonb_build_object('otp_mac',repeat('2',64)))->>'ok')::boolean,false,'Sixth attempt denied even with correct code');
select is((public.recovery_receipt('verify',repeat('c',64),jsonb_build_object('otp_mac',repeat('3',64)))->>'ok')::boolean,false,'Expired correct code denied');
update cots_private.password_recovery_limits set last_request=now()-interval '61 seconds' where bucket='email:'||repeat('e',64);
select is((public.recovery_receipt('request',repeat('d',64),jsonb_build_object('email_key',repeat('e',64),'ip_key',repeat('f',64)))->>'ok')::boolean,true,'Fresh receipt can be issued after cooldown');
insert into cots_private.password_recovery_receipts(receipt_key,email_key,state)
values(repeat('4',64),repeat('4',64),'issued');
select public.recovery_receipt('request',repeat('5',64),jsonb_build_object('email_key',repeat('4',64),'ip_key',repeat('f',64)));
select is((select state from cots_private.password_recovery_receipts where receipt_key=repeat('4',64)),'cancelled','Resend invalidates old receipt');
select is((select count(*)::integer from public.audit_events where action='password_reset'),1,'Resend never rewrites audit history');
select * from finish();
rollback;
