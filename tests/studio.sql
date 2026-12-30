-- القوائم والجدولة وفلترة التعليقات والإشارات تُفرض من الخادم
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
insert into audience_lists(id,name) values ('33333333-3333-3333-3333-333333333333','l');
insert into posts(id,author,kind,media_path,media_type,caption,audience,list_id) values ('44444444-4444-4444-4444-444444444444',auth.uid(),'post',auth.uid()::text||'/l.jpg','image','listed','list','33333333-3333-3333-3333-333333333333');
insert into posts(id,author,kind,media_path,media_type,caption,publish_at) values ('55555555-5555-5555-5555-555555555555',auth.uid(),'post',auth.uid()::text||'/s.jpg','image','later', now()+interval '1 day');
insert into interaction_prefs(words) values ('{badword}');
insert into posts(id,author,kind,media_path,media_type,caption) values ('66666666-6666-6666-6666-666666666666',auth.uid(),'post',auth.uid()::text||'/c.jpg','image','open');
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000b"}',false);
do $$ begin if exists(select 1 from posts where caption in ('listed','later')) then raise exception 'hidden post visible'; end if; end $$;
insert into comments(post_id,author,body) values ('66666666-6666-6666-6666-666666666666',auth.uid(),'a BadWord here');
do $$ begin if not exists(select 1 from comments where body='a BadWord here' and hidden) then raise exception 'not filtered'; end if; end $$;
do $$ begin if post_stats('66666666-6666-6666-6666-666666666666') is not null then raise exception 'stats leaked'; end if; end $$;
do $$ begin insert into posts(author,kind,media_path,media_type,list_id,audience) values (auth.uid(),'post',auth.uid()::text||'/x.jpg','image','33333333-3333-3333-3333-333333333333','list'); raise exception 'used another list'; exception when insufficient_privilege then null; end $$;
insert into interaction_prefs(approve_tags) values (true);
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
insert into audience_members values ('33333333-3333-3333-3333-333333333333','00000000-0000-0000-0000-00000000000b');
update posts set publish_at = null where id='55555555-5555-5555-5555-555555555555';
update posts set caption = 'open @' || (select username from profiles where id='00000000-0000-0000-0000-00000000000b') where id='66666666-6666-6666-6666-666666666666';
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000b"}',false);
do $$ begin if (select count(*) from posts where caption in ('listed','later'))<>2 then raise exception 'member or published post hidden'; end if; end $$;
do $$ begin if not exists(select 1 from mentions where user_id=auth.uid() and status='pending') then raise exception 'mention not pending'; end if; end $$;
update mentions set status='active' where user_id=auth.uid();
reset role;
\echo STUDIO OK
