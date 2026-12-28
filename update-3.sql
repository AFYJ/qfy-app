-- QFY تحديث 3: القصص (الخصوصية والمدة والأبرز) وإعدادات المحادثة. لا يحذف أي بيانات.
-- شغّله مرة واحدة بعد update-2.sql
begin;

alter table public.profiles
  add column story_audience text not null default 'everyone' check (story_audience in ('everyone','followers','close')),
  add column story_replies text not null default 'everyone' check (story_replies in ('everyone','followers','none'));
alter table public.posts add column expires_at timestamptz,
  add column audience text not null default '' check (audience in ('','everyone','followers','close'));
update public.posts set expires_at = created_at + interval '24 hours' where kind = 'story';
alter table public.chat_prefs add column muted boolean not null default false;
alter table public.messages add column forwarded boolean not null default false;

create table public.close_friends (user_id uuid references public.profiles(id) on delete cascade,
  friend_id uuid references public.profiles(id) on delete cascade, primary key (user_id, friend_id));
create table public.story_hidden (user_id uuid references public.profiles(id) on delete cascade,
  hidden_id uuid references public.profiles(id) on delete cascade, primary key (user_id, hidden_id));
create table public.highlights (id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 30), created_at timestamptz not null default now());
create table public.highlight_items (highlight_id uuid references public.highlights(id) on delete cascade,
  post_id uuid references public.posts(id) on delete cascade, created_at timestamptz not null default now(),
  primary key (highlight_id, post_id));

-- مدة القصة: 24 ساعة افتراضياً ولا تزيد عن 48
create function public.on_story() returns trigger language plpgsql as $$
begin
  if new.kind = 'story' then
    new.expires_at := least(coalesce(new.expires_at, new.created_at + interval '24 hours'), new.created_at + interval '48 hours');
  end if;
  return new;
end $$;
create trigger t_story before insert on public.posts for each row execute function public.on_story();

create function public.story_visible(pid uuid, who uuid, aud text, ex timestamptz) returns boolean
language sql stable security definer set search_path = public as $$
  select not exists(select 1 from story_hidden where user_id=who and hidden_id=auth.uid())
    and case coalesce(nullif(aud,''), (select story_audience from profiles where id=who))
          when 'followers' then follows_active(auth.uid(), who)
          when 'close' then exists(select 1 from close_friends where user_id=who and friend_id=auth.uid())
          else true end
    and (ex > now() or exists(select 1 from highlight_items where post_id=pid)) $$;

create function public.can_reply_story(pid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select p.kind <> 'story' or p.author = auth.uid()
      or pr.story_replies = 'everyone' or (pr.story_replies = 'followers' and follows_active(auth.uid(), p.author))
    from posts p join profiles pr on pr.id = p.author where p.id = pid), false) $$;

drop policy po_sel on public.posts;
create policy po_sel on public.posts for select to authenticated using (
  author=auth.uid() or (public.can_see(author) and not archived
    and (kind<>'story' or public.story_visible(id, author, audience, expires_at))));

-- الرد على القصة يتبع إعداد صاحبها، أما المشاركة فلا
create policy story_reply on public.messages as restrictive for insert to authenticated
  with check (post_id is null or kind = 'post' or public.can_reply_story(post_id));

grant update (story_audience, story_replies) on public.profiles to authenticated;
grant insert (expires_at, audience) on public.posts to authenticated;
grant insert (forwarded) on public.messages to authenticated;
revoke all on public.close_friends, public.story_hidden, public.highlights, public.highlight_items from anon, authenticated;
grant select, insert, delete on public.close_friends, public.story_hidden, public.highlights, public.highlight_items to authenticated;
grant update (title) on public.highlights to authenticated;

do $$ declare t text; begin
  foreach t in array array['close_friends','story_hidden','highlights','highlight_items'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy mfa on public.%I as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok())', t);
  end loop;
end $$;

create policy cf_all on public.close_friends for all to authenticated using (user_id=auth.uid()) with check (user_id=auth.uid());
create policy sh_all on public.story_hidden for all to authenticated using (user_id=auth.uid()) with check (user_id=auth.uid());
create policy hl_sel on public.highlights for select to authenticated using (user_id=auth.uid() or public.can_see(user_id));
create policy hl_own on public.highlights for all to authenticated using (user_id=auth.uid()) with check (user_id=auth.uid());
create policy hi_sel on public.highlight_items for select to authenticated using (
  exists(select 1 from public.highlights h where h.id=highlight_id));
create policy hi_ins on public.highlight_items for insert to authenticated with check (
  exists(select 1 from public.highlights h where h.id=highlight_id and h.user_id=auth.uid())
  and exists(select 1 from public.posts p where p.id=post_id and p.author=auth.uid() and p.kind='story'));
create policy hi_del on public.highlight_items for delete to authenticated using (
  exists(select 1 from public.highlights h where h.id=highlight_id and h.user_id=auth.uid()));
commit;
