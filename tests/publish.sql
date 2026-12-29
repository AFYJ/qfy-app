-- جمهور «أنا فقط» لا يراه غير صاحبه، ومنع المشاركة وإعادة النشر يُفرض من الخادم
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
insert into posts(id,author,kind,media_path,media_type,caption,audience) values ('11111111-1111-1111-1111-111111111111',auth.uid(),'post',auth.uid()::text||'/me.jpg','image','only-me','me');
insert into posts(id,author,kind,media_path,media_type,caption,allow_share,allow_repost) values ('22222222-2222-2222-2222-222222222222',auth.uid(),'post',auth.uid()::text||'/no.jpg','image','locked',false,false);
insert into publish_prefs(user_id,data) values (auth.uid(),'{"audience":"followers"}');
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000b"}',false);
do $$ begin if exists(select 1 from posts where caption='only-me') then raise exception 'private post visible'; end if; end $$;
do $$ begin if not exists(select 1 from posts where caption='locked') then raise exception 'public post hidden'; end if; end $$;
do $$ begin insert into reposts(post_id,user_id) values ('22222222-2222-2222-2222-222222222222',auth.uid()); raise exception 'reposted'; exception when insufficient_privilege then null; end $$;
do $$ begin insert into messages(sender,recipient,kind,body,post_id) values (auth.uid(),'00000000-0000-0000-0000-00000000000a','post','x','22222222-2222-2222-2222-222222222222'); raise exception 'shared'; exception when insufficient_privilege then null; end $$;
do $$ begin if exists(select 1 from publish_prefs) then raise exception 'prefs leaked'; end if; end $$;
reset role;
\echo PUBLISH OK
