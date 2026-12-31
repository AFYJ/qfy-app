reset role;
delete from push_tokens; delete from net.requests;
insert into auth.sessions(id,user_id) values ('a0000000-0000-0000-0000-000000000009','00000000-0000-0000-0000-00000000000b');
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000b","session_id":"a0000000-0000-0000-0000-000000000009"}',false);
select register_push('tok-b');
reset role;
select set_config('req.jwt','',false);
select send_push('00000000-0000-0000-0000-00000000000b','t','b','x');
do $$ begin if (select count(*) from net.requests) <> 1 then raise exception 'live session'; end if; end $$;
delete from auth.sessions where id = 'a0000000-0000-0000-0000-000000000009';
select send_push('00000000-0000-0000-0000-00000000000b','t','b','x');
do $$ begin if (select count(*) from net.requests) <> 1 then raise exception 'ended session still pushed'; end if; end $$;
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
select count(*) as chats from my_chats() \gset
insert into blocks(blocker,blocked) values (auth.uid(),'00000000-0000-0000-0000-00000000000c');
do $$ begin if exists(select 1 from my_chats() where peer='00000000-0000-0000-0000-00000000000c') then raise exception 'blocked chat'; end if; end $$;
reset role;
select set_config('req.jwt','',false);
\echo FINAL OK
