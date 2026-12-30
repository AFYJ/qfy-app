-- قائمة المحادثات: صف لكل طرف، ولا يرى أحد محادثات غيره
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
insert into messages(sender,recipient,body) values (auth.uid(),'00000000-0000-0000-0000-00000000000b','one');
insert into messages(sender,recipient,body) values (auth.uid(),'00000000-0000-0000-0000-00000000000b','two');
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000b"}',false);
do $$ begin
  if (select count(*) from my_chats() where peer='00000000-0000-0000-0000-00000000000a') <> 1 then raise exception 'one row per peer'; end if;
  if (select unread from my_chats() where peer='00000000-0000-0000-0000-00000000000a') < 2 then raise exception 'unread'; end if;
end $$;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-0000000000ff"}',false);
do $$ begin if exists(select 1 from my_chats()) then raise exception 'leak'; end if; end $$;
reset role;
\echo CHATS OK
