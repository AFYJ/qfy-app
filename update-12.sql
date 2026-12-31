-- تحديث 12: بحث يفهم اختلاف الكتابة العربية ويتسامح مع الأخطاء، وإعجاب بالتعليقات
create extension if not exists pg_trgm;

-- الألف المقصورة والياء تُكتبان بالتبادل
create or replace function public.ar_norm(s text) returns text language sql immutable as $$
  select translate(regexp_replace(lower(coalesce(s, '')), '[ًٌٍَُِّْٰـ]', '', 'g'), 'أإآٱىةؤئ', 'اااايهوي') $$;

-- كل الدوال تعمل بصلاحية السائل، فتسري عليها قواعد الخصوصية والحظر
create or replace function public.search_people(q text) returns setof public.profiles
language sql stable set search_path = public, extensions as $$
  select p.* from profiles p, (select ar_norm(trim(leading '@' from trim(q))) as n) x
  where x.n <> '' and p.id <> auth.uid() and (strpos(ar_norm(p.username), x.n) > 0 or strpos(ar_norm(p.name), x.n) > 0
    or similarity(ar_norm(p.username), x.n) > .35 or similarity(ar_norm(p.name), x.n) > .35)
  order by (ar_norm(p.username) = x.n) desc, (strpos(ar_norm(p.username), x.n) = 1) desc,
    (strpos(ar_norm(p.username), x.n) > 0 or strpos(ar_norm(p.name), x.n) > 0) desc, similarity(ar_norm(p.username), x.n) desc
  limit 30 $$;

create or replace function public.search_posts(q text, want text) returns setof public.posts
language sql stable set search_path = public, extensions as $$
  select p.* from posts p, (select ar_norm(ltrim(trim(q), '#')) as n, left(trim(q), 1) = '#' as tag) x
  where p.kind = want and want in ('post', 'reel') and not p.archived and (p.publish_at is null or p.publish_at <= now()) and x.n <> ''
    and case when x.tag then exists(select 1 from unnest(p.tags) t where ar_norm(t) = x.n) else strpos(ar_norm(p.caption), x.n) > 0 end
  order by p.created_at desc limit 60 $$;

create or replace function public.search_tags(q text) returns table(tag text, uses bigint)
language sql stable set search_path = public, extensions as $$
  select t, count(*) from posts p cross join lateral unnest(p.tags) t, (select ar_norm(ltrim(trim(q), '#')) as n) x
  where p.kind in ('post', 'reel') and not p.archived and (p.publish_at is null or p.publish_at <= now()) and x.n <> '' and strpos(ar_norm(t), x.n) > 0
  group by t order by 2 desc, 1 limit 30 $$;

revoke all on function public.search_people(text), public.search_posts(text, text), public.search_tags(text) from public, anon;
grant execute on function public.ar_norm(text), public.search_people(text), public.search_posts(text, text), public.search_tags(text) to authenticated;

alter table public.comments add column if not exists like_count int not null default 0;
create table if not exists public.comment_likes (
  comment_id uuid not null references public.comments(id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  primary key (comment_id, user_id));
revoke all on public.comment_likes from anon, authenticated;
grant select, insert, delete on public.comment_likes to authenticated;
alter table public.comment_likes enable row level security;
drop policy if exists mfa on public.comment_likes;
create policy mfa on public.comment_likes as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok());
drop policy if exists cl_sel on public.comment_likes;
create policy cl_sel on public.comment_likes for select to authenticated using (exists(select 1 from public.comments c where c.id = comment_id));
drop policy if exists cl_ins on public.comment_likes;
create policy cl_ins on public.comment_likes for insert to authenticated with check (user_id = auth.uid() and exists(select 1 from public.comments c where c.id = comment_id));
drop policy if exists cl_del on public.comment_likes;
create policy cl_del on public.comment_likes for delete to authenticated using (user_id = auth.uid());

create or replace function public.on_comment_like() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then update comments set like_count = like_count + 1 where id = new.comment_id;
  else update comments set like_count = greatest(like_count - 1, 0) where id = old.comment_id; end if;
  return null;
end $$;
drop trigger if exists t_comment_like on public.comment_likes;
create trigger t_comment_like after insert or delete on public.comment_likes for each row execute function public.on_comment_like();
