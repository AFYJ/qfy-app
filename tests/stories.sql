-- يختبر خصوصية القصص ومدتها
insert into auth.users values ('00000000-0000-0000-0000-00000000000a'),('00000000-0000-0000-0000-00000000000b'),('00000000-0000-0000-0000-00000000000c');
insert into profiles(id,username) values ('00000000-0000-0000-0000-00000000000a','aaa'),('00000000-0000-0000-0000-00000000000b','bbb'),('00000000-0000-0000-0000-00000000000c','ccc');
insert into follows values ('00000000-0000-0000-0000-00000000000b','00000000-0000-0000-0000-00000000000a','active');
create function pg_temp.as_user(u text) returns void language sql as $$ select set_config('req.jwt', format('{"sub":"00000000-0000-0000-0000-00000000000%s"}', u), false) $$;
create function pg_temp.expect(n int, label text) returns void language plpgsql as $$
declare got int; begin select count(*) into got from posts; if got <> n then raise exception '%: expected %, got %', label, n, got; end if; end $$;
grant execute on all functions in schema pg_temp to authenticated;

set role authenticated;
select pg_temp.as_user('a');
insert into posts(id,author,kind,media_path,media_type) values ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-00000000000a','story','00000000-0000-0000-0000-00000000000a/1.jpg','image');
select pg_temp.as_user('b'); select pg_temp.expect(1,'follower sees public story');
select pg_temp.as_user('c'); select pg_temp.expect(1,'everyone sees public story');
select pg_temp.as_user('a'); update profiles set story_audience='followers' where id=auth.uid();
select pg_temp.as_user('c'); select pg_temp.expect(0,'followers only');
select pg_temp.as_user('a'); update profiles set story_audience='close' where id=auth.uid();
select pg_temp.as_user('b'); select pg_temp.expect(0,'close friends only');
select pg_temp.as_user('a'); insert into close_friends values (auth.uid(),'00000000-0000-0000-0000-00000000000b');
select pg_temp.as_user('b'); select pg_temp.expect(1,'close friend sees');
select pg_temp.as_user('a'); insert into story_hidden values (auth.uid(),'00000000-0000-0000-0000-00000000000b');
select pg_temp.as_user('b'); select pg_temp.expect(0,'hidden from b');
select pg_temp.as_user('a'); delete from story_hidden; update profiles set story_audience='everyone', story_replies='none' where id=auth.uid();
select pg_temp.as_user('b');
do $$ begin
  insert into messages(sender,recipient,body,post_id) values (auth.uid(),'00000000-0000-0000-0000-00000000000a','hi','10000000-0000-0000-0000-000000000001');
  raise exception 'reply should be refused';
exception when insufficient_privilege then null; end $$;
reset role;
update posts set expires_at = now() - interval '1 minute';
set role authenticated;
select pg_temp.as_user('b'); select pg_temp.expect(0,'expired');
select pg_temp.as_user('a'); select pg_temp.expect(1,'author keeps archive');
insert into highlights(id,user_id,title) values ('20000000-0000-0000-0000-000000000001',auth.uid(),'t');
insert into highlight_items(highlight_id,post_id) values ('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001');
select pg_temp.as_user('b'); select pg_temp.expect(1,'highlight stays visible');
reset role;
\echo STORIES OK
