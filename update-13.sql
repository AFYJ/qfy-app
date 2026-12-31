-- تحديث 13: إعدادات الإشعارات حسب النوع، إشعار إعجاب التعليق، آخر ظهور، طلبات المراسلة
create table if not exists public.notify_prefs (
  user_id uuid primary key default auth.uid() references public.profiles(id) on delete cascade,
  likes boolean not null default true, comments boolean not null default true, mentions boolean not null default true,
  follows boolean not null default true, messages boolean not null default true);
create table if not exists public.presence (
  user_id uuid primary key default auth.uid() references public.profiles(id) on delete cascade,
  seen_at timestamptz not null default now(), visible boolean not null default true);
do $$ declare t text; begin
  foreach t in array array['notify_prefs','presence'] loop
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select, insert, update on public.%I to authenticated', t);
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists mfa on public.%I', t);
    execute format('create policy mfa on public.%I as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok())', t);
    execute format('drop policy if exists own on public.%I', t);
    execute format('create policy own on public.%I for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid())', t);
  end loop;
end $$;

-- آخر ظهور: للطرفين المتبادلين فقط. من يخفي ظهوره لا يرى ظهور غيره
create or replace function public.last_seen(other uuid) returns timestamptz language sql stable security definer set search_path = public as $$
  select p.seen_at from presence p where p.user_id = other and p.visible and mfa_ok()
    and coalesce((select visible from presence where user_id = auth.uid()), true)
    and not is_blocked(auth.uid(), other)
    and exists(select 1 from messages where sender = other and recipient = auth.uid()) $$;

-- من راسلني ولا أتابعه ولم أرد عليه
create or replace function public.chat_requests() returns setof uuid language sql stable security invoker set search_path = public as $$
  select distinct m.sender from messages m where m.recipient = auth.uid()
    and not exists(select 1 from follows f where f.follower = auth.uid() and f.following = m.sender and f.status = 'active')
    and not exists(select 1 from messages x where x.sender = auth.uid() and x.recipient = m.sender) $$;
revoke all on function public.last_seen(uuid), public.chat_requests() from public, anon;
grant execute on function public.last_seen(uuid), public.chat_requests() to authenticated;

create or replace function public.on_comment_like() returns trigger language plpgsql security definer set search_path = public as $$
declare c comments;
begin
  if tg_op = 'INSERT' then
    update comments set like_count = like_count + 1 where id = new.comment_id returning * into c;
    perform notify(c.author, new.user_id, 'comment_like', c.post_id, c.body);
  else
    update comments set like_count = greatest(like_count - 1, 0) where id = old.comment_id returning * into c;
    if c.id is not null then delete from notifications where user_id = c.author and actor = old.user_id and type = 'comment_like' and post_id = c.post_id and body = left(c.body, 140); end if;
  end if;
  return null;
end $$;

create or replace function public.on_activity_push() returns trigger language plpgsql security definer set search_path = public as $$
declare w notify_prefs; story boolean;
begin
  select * into w from notify_prefs where user_id = new.user_id;
  if found and not (case when new.type in ('like','comment_like') then w.likes when new.type in ('comment','reply') then w.comments
      when new.type = 'mention' then w.mentions when new.type in ('follow','request','accepted') then w.follows else true end) then return null; end if;
  story := exists(select 1 from posts where id = new.post_id and kind = 'story');
  perform send_push(new.user_id, 'Take time', (select username from profiles where id = new.actor) || ' ' ||
    case new.type when 'like' then case when story then 'أعجبته قصتك' else 'أعجبه منشورك' end when 'comment_like' then 'أعجبه تعليقك'
      when 'comment' then 'علّق: ' || new.body when 'reply' then 'رد على تعليقك: ' || new.body
      when 'follow' then 'بدأ بمتابعتك' when 'request' then 'يطلب متابعتك' when 'accepted' then 'قبل طلب متابعتك' when 'mention' then 'أشار إليك' else 'تفاعل معك' end,
    'activity');
  return null;
exception when others then return null;
end $$;

create or replace function public.on_message_push() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from chat_prefs where user_id = new.recipient and other_id = new.sender and muted)
     and not exists (select 1 from notify_prefs where user_id = new.recipient and not messages) then
    perform send_push(new.recipient, (select username from profiles where id = new.sender),
      case new.kind when 'image' then '📷 صورة' when 'video' then '🎬 فيديو' when 'audio' then '🎤 رسالة صوتية' when 'post' then '↗ منشور' else new.body end,
      new.sender::text);
  end if;
  return null;
exception when others then return null;
end $$;
