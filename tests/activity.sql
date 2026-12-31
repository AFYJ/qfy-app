reset role;
delete from messages; delete from notifications;
insert into messages(sender,recipient,body) values ('00000000-0000-0000-0000-00000000000c','00000000-0000-0000-0000-00000000000a','hi');
insert into comment_likes values ('91000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-00000000000c');
do $$ begin if not exists(select 1 from notifications where type='comment_like') then raise exception 'note'; end if; end $$;
delete from comment_likes where user_id='00000000-0000-0000-0000-00000000000c';
do $$ begin if exists(select 1 from notifications where type='comment_like') then raise exception 'unnote'; end if; end $$;
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000c"}',false);
insert into presence default values;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
do $$ begin
  if not exists(select 1 from chat_requests() r where r = '00000000-0000-0000-0000-00000000000c') then raise exception 'request'; end if;
  if last_seen('00000000-0000-0000-0000-00000000000c') is null then raise exception 'seen'; end if;
  if exists(select 1 from presence) then raise exception 'leak'; end if;
end $$;
insert into presence(visible) values (false);
do $$ begin if last_seen('00000000-0000-0000-0000-00000000000c') is not null then raise exception 'reciprocal'; end if; end $$;
insert into messages(sender,recipient,body) values (auth.uid(),'00000000-0000-0000-0000-00000000000c','ok');
do $$ begin if exists(select 1 from chat_requests()) then raise exception 'answered'; end if; end $$;
reset role;
\echo ACTIVITY OK
