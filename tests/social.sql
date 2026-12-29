-- التفاعلات للطرفين فقط، وإعادة النشر لمنشور غيرك وباسمك فقط
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
select react(id, '❤️') from messages where body='live';
do $$ begin if not exists(select 1 from messages where body='live' and reactions->>'00000000-0000-0000-0000-00000000000a'='❤️') then raise exception 'reaction missing'; end if; end $$;
select react(id, '') from messages where body='live';
do $$ begin if exists(select 1 from messages where body='live' and reactions<>'{}') then raise exception 'reaction not removed'; end if; end $$;
do $$ begin insert into reposts(post_id,user_id) values (gen_random_uuid(), auth.uid()); raise exception 'reposted a missing post'; exception when insufficient_privilege or foreign_key_violation then null; end $$;
do $$ begin insert into reposts(post_id,user_id) values (gen_random_uuid(), '00000000-0000-0000-0000-00000000000b'); raise exception 'reposted as another'; exception when insufficient_privilege or foreign_key_violation then null; end $$;
reset role;
\echo SOCIAL OK
