reset role;
delete from notifications;
insert into auth.sessions(id,user_id) values ('a0000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-00000000000a'),('a0000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-00000000000a');
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a","session_id":"a0000000-0000-0000-0000-000000000001"}',false);
select note_session('phone one'); select note_session('phone one');
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a","session_id":"a0000000-0000-0000-0000-000000000002"}',false);
select note_session('phone two');
do $$ begin
  if (select count(*) from notifications where type='login') <> 1 then raise exception 'alert'; end if;
  if (select count(*) from my_sessions()) <> 2 then raise exception 'list'; end if;
end $$;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000b"}',false);
select end_session('a0000000-0000-0000-0000-000000000001');
do $$ begin if exists(select 1 from my_sessions()) then raise exception 'leak'; end if; end $$;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
do $$ begin if (select count(*) from my_sessions()) <> 2 then raise exception 'foreign end'; end if; end $$;
select end_session('a0000000-0000-0000-0000-000000000001');
do $$ begin if (select count(*) from my_sessions()) <> 1 then raise exception 'end'; end if; end $$;
do $$ begin for i in 1..10 loop insert into feedback(kind,body) values ('idea','abcdef'); end loop;
  begin insert into feedback(kind,body) values ('idea','abcdef'); raise exception 'no limit';
  exception when raise_exception then if sqlerrm <> 'rate_limit' then raise; end if; end;
  if exists(select 1 from feedback) then raise exception 'feedback leak'; end if;
end $$;
reset role;
select set_config('req.jwt','',false);
\echo SECURITY OK
