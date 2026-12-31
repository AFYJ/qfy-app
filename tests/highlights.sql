set role authenticated;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000a"}',false);
insert into highlights(user_id,title) values (auth.uid(),'سفر');
update highlights set position = 2, cover = gen_random_uuid() where title = 'سفر';
do $$ begin if not exists(select 1 from highlights where position = 2) then raise exception 'own update failed'; end if; end $$;
select set_config('req.jwt','{"sub":"00000000-0000-0000-0000-00000000000b"}',false);
update highlights set position = 9;
reset role;
do $$ begin if exists(select 1 from highlights where position = 9 and user_id = '00000000-0000-0000-0000-00000000000a') then raise exception 'foreign update'; end if; end $$;
\echo HIGHLIGHTS OK
