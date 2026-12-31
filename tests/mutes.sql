-- الكتم والإخفاء لا يراهما ولا يكتبهما غير صاحبهما
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
insert into mutes(muted_id) values ('00000000-0000-0000-0000-00000000000b');
insert into hidden_posts(post_id) values ('66666666-6666-6666-6666-666666666666');
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000b"}',false);
do $$ begin if exists(select 1 from mutes) or exists(select 1 from hidden_posts) then raise exception 'leak'; end if; end $$;
do $$ begin insert into mutes(user_id,muted_id) values ('00000000-0000-0000-0000-00000000000a', auth.uid()); raise exception 'forged'; exception when insufficient_privilege then null; end $$;
reset role;
\echo MUTES OK
