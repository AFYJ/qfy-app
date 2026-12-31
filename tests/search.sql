reset role;
insert into posts(id,author,kind,media_path,media_type,caption,tags) values
  ('90000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-00000000000a','post','00000000-0000-0000-0000-00000000000a/s.jpg','image','رِحْلَةٌ إلى أربيل','{أربيل}');
insert into comments(id,post_id,author,body) values ('91000000-0000-0000-0000-000000000001','90000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-00000000000a','hi');
set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
do $$ begin
  if not exists(select 1 from search_posts('رحله الى اربيل','post')) then raise exception 'arabic'; end if;
  if not exists(select 1 from search_posts('#اربيل','post')) then raise exception 'tag'; end if;
  if not exists(select 1 from search_tags('ارب')) then raise exception 'tags'; end if;
  if not exists(select 1 from search_people('@bbb')) then raise exception 'people'; end if;
  if exists(select 1 from search_posts('%','post')) then raise exception 'wildcard'; end if;
end $$;
insert into comment_likes(comment_id) values ('91000000-0000-0000-0000-000000000001');
do $$ begin if (select like_count from comments where id='91000000-0000-0000-0000-000000000001') <> 1 then raise exception 'count'; end if; end $$;
do $$ begin insert into comment_likes values ('91000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-00000000000b'); raise exception 'forged'; exception when insufficient_privilege then null; end $$;
delete from comment_likes where user_id = auth.uid();
do $$ begin if (select like_count from comments where id='91000000-0000-0000-0000-000000000001') <> 0 then raise exception 'uncount'; end if; end $$;
reset role;
\echo SEARCH OK
