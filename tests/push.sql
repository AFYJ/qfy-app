-- الرمز يُسجَّل لصاحبه، والرسالة ترسل إشعاراً، ولا أحد يرسل إشعاراً بنفسه
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
select register_push('token-a');
do $$ begin perform send_push(auth.uid(),'x','y','z'); raise exception 'client can push'; exception when insufficient_privilege then null; end $$;
do $$ begin perform 1 from private_config; raise exception 'secret readable'; exception when insufficient_privilege then null; end $$;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000b"}',false);
insert into messages(sender,recipient,body) values (auth.uid(),'00000000-0000-0000-0000-00000000000a','ping');
reset role;
do $$ begin if not exists(select 1 from net.requests where body->>'body'='ping' and body->'tokens' ? 'token-a' and length(headers->>'x-push-secret')>30) then raise exception 'push not sent'; end if; end $$;
\echo PUSH OK
