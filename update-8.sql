-- QFY تحديث 8: قوائم الجمهور، الألبومات، الجدولة، التعليقات، الإشارات، الإحصائيات
create table if not exists public.audience_lists (id uuid primary key default gen_random_uuid(), owner uuid not null default auth.uid() references public.profiles(id) on delete cascade, name text not null check (char_length(name) between 1 and 40), created_at timestamptz not null default now());
create table if not exists public.audience_members (list_id uuid references public.audience_lists(id) on delete cascade, user_id uuid references public.profiles(id) on delete cascade, primary key (list_id, user_id));

alter table public.posts add column if not exists list_id uuid references public.audience_lists(id) on delete set null,
  add column if not exists extra_media text[] not null default '{}' check (cardinality(extra_media) <= 9),
  add column if not exists cover_path text not null default '', add column if not exists publish_at timestamptz, add column if not exists ai_label boolean not null default false;
create index if not exists posts_extra on public.posts using gin (extra_media);
create index if not exists posts_cover on public.posts (cover_path) where cover_path <> '';
alter table public.posts drop constraint if exists posts_audience_check;
alter table public.posts add constraint posts_audience_check check (audience in ('','everyone','followers','close','me','list'));
grant insert (list_id, extra_media, cover_path, publish_at, ai_label) on public.posts to authenticated;
grant update (list_id, publish_at, ai_label) on public.posts to authenticated;

create or replace function public.on_post_check() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.list_id is not null and not exists(select 1 from audience_lists where id = new.list_id and owner = new.author) then raise exception 'not your list' using errcode = '42501'; end if;
  if exists(select 1 from unnest(new.extra_media) m where m not like new.author::text || '/%') or (new.cover_path <> '' and new.cover_path not like new.author::text || '/%') then raise exception 'not your file' using errcode = '42501'; end if;
  if new.kind = 'story' then new.publish_at := null; end if;
  if new.publish_at is not null and new.publish_at > now() + interval '90 days' then raise exception 'too far'; end if;
  if new.publish_at is not null and new.publish_at > now() then new.created_at := new.publish_at;
  elsif tg_op = 'UPDATE' and old.publish_at > now() then new.created_at := now(); new.publish_at := null; end if;
  return new;
end $$;
drop trigger if exists t_post_check on public.posts;
create trigger t_post_check before insert or update of publish_at, list_id on public.posts for each row execute function public.on_post_check();

create or replace function public.in_list(l uuid) returns boolean language sql stable security definer set search_path = public as $$ select exists(select 1 from audience_members where list_id = l and user_id = auth.uid()) $$;
drop policy if exists po_sel on public.posts;
create policy po_sel on public.posts for select to authenticated using (
  author = auth.uid() or (public.can_see(author) and not archived and (publish_at is null or publish_at <= now())
    and (audience <> 'list' or public.in_list(list_id))
    and case when kind = 'story' then public.story_visible(id, author, audience, expires_at) else public.post_visible(author, audience) end));
drop policy if exists qfy_read_extra on storage.objects;
create policy qfy_read_extra on storage.objects for select to authenticated using (bucket_id = 'media' and exists(select 1 from public.posts p where p.extra_media @> array[objects.name] or p.cover_path = objects.name));

alter table public.comments add column if not exists hidden boolean not null default false, add column if not exists pinned boolean not null default false;
alter table public.profiles drop constraint if exists profiles_comments_from_check;
alter table public.profiles add constraint profiles_comments_from_check check (comments_from in ('everyone','followers','following','none'));
create or replace function public.can_comment(p uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists(select 1 from posts po join profiles pr on pr.id = po.author where po.id = p and (po.author = auth.uid()
    or (not po.comments_off and (pr.comments_from = 'everyone' or (pr.comments_from = 'followers' and follows_active(auth.uid(), po.author))
      or (pr.comments_from = 'following' and follows_active(po.author, auth.uid())))))) $$;

create table if not exists public.interaction_prefs (user_id uuid primary key default auth.uid() references public.profiles(id) on delete cascade,
  words text[] not null default '{}' check (cardinality(words) <= 100), links boolean not null default false,
  mentions_from text not null default 'everyone' check (mentions_from in ('everyone','followers','following','none')), approve_tags boolean not null default false);
create table if not exists public.comment_restricted (owner uuid not null default auth.uid() references public.profiles(id) on delete cascade, user_id uuid references public.profiles(id) on delete cascade, primary key (owner, user_id));

create or replace function public.on_comment_filter() returns trigger language plpgsql security definer set search_path = public as $$
declare owner_id uuid := (select author from posts where id = new.post_id);
begin
  new.pinned := false;
  new.hidden := new.author <> owner_id and (
    exists(select 1 from comment_restricted r where r.owner = owner_id and r.user_id = new.author)
    or exists(select 1 from interaction_prefs f, unnest(f.words) w where f.user_id = owner_id and w <> '' and position(lower(w) in lower(new.body)) > 0)
    or (new.body ~* '(https?://|www\.)' and exists(select 1 from interaction_prefs where user_id = owner_id and links))
    or (select count(*) from comments c where c.post_id = new.post_id and c.author = new.author and c.body = new.body) >= 2);
  return new;
end $$;
drop trigger if exists t_comment_filter on public.comments;
create trigger t_comment_filter before insert on public.comments for each row execute function public.on_comment_filter();
drop policy if exists c_hidden on public.comments;
create policy c_hidden on public.comments as restrictive for select to authenticated using (
  not hidden or author = auth.uid() or exists(select 1 from public.posts p where p.id = post_id and p.author = auth.uid()));
create or replace function public.moderate_comment(cid uuid, hide boolean, pin boolean) returns void language sql security definer set search_path = public as $$
  update comments c set hidden = hide, pinned = pin and not hide from posts p where c.id = cid and p.id = c.post_id and p.author = auth.uid() and mfa_ok() $$;

create table if not exists public.mentions (post_id uuid references public.posts(id) on delete cascade, user_id uuid references public.profiles(id) on delete cascade,
  status text not null default 'active' check (status in ('active','pending')), created_at timestamptz not null default now(), primary key (post_id, user_id));

create or replace function public.may_mention(target uuid, from_id uuid) returns boolean language sql stable security definer set search_path = public as $$
  select case coalesce((select mentions_from from interaction_prefs where user_id = target), 'everyone')
    when 'everyone' then true when 'followers' then follows_active(from_id, target) when 'following' then follows_active(target, from_id) else false end $$;
create or replace function public.mention(txt text, from_id uuid, p uuid, author uuid) returns void language sql security definer set search_path = public as $$
  select notify(pr.id, from_id, 'mention', p, txt) from profiles pr
  where pr.username in (select distinct lower(rtrim(m[1],'.')) from regexp_matches(txt, '@([A-Za-z0-9_.]{3,20})', 'g') m limit 10)
    and user_sees(pr.id, author) and may_mention(pr.id, from_id) $$;

create or replace function public.on_post_note() returns trigger language plpgsql security definer set search_path = public as $$
declare t record;
begin
  delete from mentions x using profiles pr where x.post_id = new.id and pr.id = x.user_id and position('@' || pr.username in lower(new.caption)) = 0;
  for t in select pr.id from profiles pr where pr.id <> new.author and pr.username in (select distinct lower(rtrim(m[1],'.')) from regexp_matches(new.caption, '@([A-Za-z0-9_.]{3,20})', 'g') m limit 10) loop
    if user_sees(t.id, new.author) and may_mention(t.id, new.author) then
      insert into mentions(post_id, user_id, status) values (new.id, t.id, case when exists(select 1 from interaction_prefs where user_id = t.id and approve_tags) then 'pending' else 'active' end) on conflict do nothing;
      if found and (new.publish_at is null or new.publish_at <= now()) then perform notify(t.id, new.author, 'mention', new.id, new.caption); end if;
    end if;
  end loop;
  return null;
end $$;
drop trigger if exists t_post_note on public.posts;
create trigger t_post_note after insert or update of caption on public.posts for each row execute function public.on_post_note();

create or replace function public.on_comment_note() returns trigger language plpgsql security definer set search_path = public as $$
declare owner_id uuid := (select author from posts where id = new.post_id);
begin
  if new.hidden then return null; end if;
  perform notify(owner_id, new.author, 'comment', new.post_id, new.body);
  if new.parent is not null then perform notify((select author from comments where id = new.parent and author <> owner_id), new.author, 'reply', new.post_id, new.body); end if;
  perform mention(new.body, new.author, new.post_id, owner_id);
  return null;
end $$;

create or replace function public.post_stats(pid uuid) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('views', p.view_count, 'likes', p.like_count, 'comments', p.comment_count,
    'shares', (select count(*) from messages m where m.post_id = p.id and m.kind = 'post'),
    'saves', (select count(*) from saves s where s.post_id = p.id), 'reposts', (select count(*) from reposts r where r.post_id = p.id))
  from posts p where p.id = pid and p.author = auth.uid() and mfa_ok() $$;

revoke all on function public.moderate_comment(uuid, boolean, boolean), public.post_stats(uuid), public.in_list(uuid), public.may_mention(uuid, uuid) from public, anon;
grant execute on function public.moderate_comment(uuid, boolean, boolean), public.post_stats(uuid), public.in_list(uuid) to authenticated;
revoke execute on function public.may_mention(uuid, uuid), public.mention(text, uuid, uuid, uuid) from authenticated, anon, public;

revoke all on public.audience_lists, public.audience_members, public.interaction_prefs, public.comment_restricted, public.mentions from anon, authenticated;
grant select, insert, update, delete on public.audience_lists, public.audience_members, public.interaction_prefs, public.comment_restricted to authenticated;
grant select, delete on public.mentions to authenticated;
grant update (status) on public.mentions to authenticated;
alter table public.audience_lists enable row level security;
alter table public.audience_members enable row level security;
alter table public.interaction_prefs enable row level security;
alter table public.comment_restricted enable row level security;
alter table public.mentions enable row level security;
do $$ declare t text; begin
  foreach t in array array['audience_lists','audience_members','interaction_prefs','comment_restricted','mentions'] loop
    execute format('drop policy if exists mfa on public.%I', t);
    execute format('create policy mfa on public.%I as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok())', t);
  end loop; end $$;
drop policy if exists al_own on public.audience_lists;
create policy al_own on public.audience_lists for all to authenticated using (owner = auth.uid()) with check (owner = auth.uid());
drop policy if exists am_own on public.audience_members;
create policy am_own on public.audience_members for all to authenticated using (exists(select 1 from public.audience_lists l where l.id = list_id and l.owner = auth.uid())) with check (exists(select 1 from public.audience_lists l where l.id = list_id and l.owner = auth.uid()));
drop policy if exists ip_own on public.interaction_prefs;
create policy ip_own on public.interaction_prefs for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists cr_own on public.comment_restricted;
create policy cr_own on public.comment_restricted for all to authenticated using (owner = auth.uid()) with check (owner = auth.uid());
drop policy if exists mn_sel on public.mentions;
create policy mn_sel on public.mentions for select to authenticated using (user_id = auth.uid() or (status = 'active' and exists(select 1 from public.posts p where p.id = post_id)));
drop policy if exists mn_upd on public.mentions;
create policy mn_upd on public.mentions for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists mn_del on public.mentions;
create policy mn_del on public.mentions for delete to authenticated using (user_id = auth.uid());

-- فحص التعليق الأب بدالة حتى لا تستدعي سياسة التعليقات نفسها
create or replace function public.parent_ok(parent_id uuid, pid uuid) returns boolean language sql stable security definer set search_path = public as $$
  select parent_id is null or exists(select 1 from comments where id = parent_id and post_id = pid) $$;
revoke all on function public.parent_ok(uuid, uuid) from public, anon;
grant execute on function public.parent_ok(uuid, uuid) to authenticated;
drop policy if exists c_ins on public.comments;
create policy c_ins on public.comments for insert to authenticated with check (
  author = auth.uid() and exists(select 1 from public.posts p where p.id = post_id) and public.can_comment(post_id) and public.parent_ok(parent, post_id));
