-- الدفع الفوري: تصل الرسالة لقناة المستلم ولا يقرؤها غيره
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000b"}',false);
insert into messages(sender,recipient,body) values (auth.uid(),'00000000-0000-0000-0000-00000000000a','live');
select set_config('realtime.topic','user:00000000-0000-0000-0000-00000000000a',false);
do $$ begin if exists(select 1 from realtime.messages where topic=realtime.topic()) then raise exception 'sender can read the inbox of another'; end if; end $$;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
do $$ begin if not exists(select 1 from realtime.messages where topic=realtime.topic() and payload->>'body'='live') then raise exception 'push missing'; end if; end $$;
select set_config('realtime.topic','pair:00000000-0000-0000-0000-00000000000b:00000000-0000-0000-0000-00000000000c',false);
do $$ begin
  insert into realtime.messages(topic) values (realtime.topic());
  raise exception 'outsider could type in a pair';
exception when insufficient_privilege then null; end $$;
reset role;
\echo LIVE OK
