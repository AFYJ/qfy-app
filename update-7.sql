-- QFY تحديث 7: إعدادات النشر. لا يغيّر المنشورات السابقة
alter table public.posts add column if not exists hide_likes boolean not null default false, add column if not exists allow_share boolean not null default true, add column if not exists allow_repost boolean not null default true, add column if not exists pinned boolean not null default false, add column if not exists alt text not null default '' check (char_length(alt) <= 500);
alter table public.posts drop constraint if exists posts_audience_check;
alter table public.posts add constraint posts_audience_check check (audience in ('','everyone','followers','close','me'));
grant insert (hide_likes, allow_share, allow_repost, alt) on public.posts to authenticated;
grant update (hide_likes, allow_share, allow_repost, pinned, alt, audience) on public.posts to authenticated;

create or replace function public.post_visible(who uuid, aud text) returns boolean language sql stable security definer set search_path = public as $$
  select case aud when 'followers' then follows_active(auth.uid(), who)
    when 'close' then exists(select 1 from close_friends where user_id = who and friend_id = auth.uid())
    when 'me' then false else true end $$;

drop policy if exists po_sel on public.posts;
create policy po_sel on public.posts for select to authenticated using (
  author = auth.uid() or (public.can_see(author) and not archived
    and case when kind = 'story' then public.story_visible(id, author, audience, expires_at) else public.post_visible(author, audience) end));

drop policy if exists share_allowed on public.messages;
create policy share_allowed on public.messages as restrictive for insert to authenticated
  with check (post_id is null or kind <> 'post' or exists(select 1 from public.posts p where p.id = post_id and (p.allow_share or p.author = auth.uid())));
drop policy if exists repost_allowed on public.reposts;
create policy repost_allowed on public.reposts as restrictive for insert to authenticated
  with check (exists(select 1 from public.posts p where p.id = post_id and p.allow_repost and p.audience in ('','everyone')));

create or replace function public.on_repost_off() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not new.allow_repost or new.audience not in ('','everyone') then delete from reposts where post_id = new.id; end if;
  return null;
end $$;
drop trigger if exists t_repost_off on public.posts;
create trigger t_repost_off after update of allow_repost, audience on public.posts for each row execute function public.on_repost_off();

create table if not exists public.publish_prefs (user_id uuid primary key references public.profiles(id) on delete cascade, data jsonb not null default '{}' check (pg_column_size(data) < 2000), updated_at timestamptz not null default now());
alter table public.publish_prefs enable row level security;
revoke all on public.publish_prefs from anon, authenticated;
grant select, insert, update on public.publish_prefs to authenticated;
drop policy if exists mfa on public.publish_prefs;
create policy mfa on public.publish_prefs as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok());
drop policy if exists pp_own on public.publish_prefs;
create policy pp_own on public.publish_prefs for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
