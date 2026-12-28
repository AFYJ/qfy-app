-- QFY تحديث 2: شغّله مرة واحدة بعد supabase.sql. لا يحذف أي بيانات.
begin;

alter table public.profiles add column suspended boolean not null default false;
alter table public.posts add column overlays jsonb not null default '[]' check (pg_column_size(overlays) < 8000),
  add column frame jsonb not null default '{}' check (pg_column_size(frame) < 500),
  add column view_count int not null default 0;
alter table public.comments add column parent uuid references public.comments(id) on delete cascade;
alter table public.reports add column user_id uuid references public.profiles(id) on delete cascade;
alter table public.messages drop constraint messages_body_check;
alter table public.messages alter column body set default '';
alter table public.messages
  add column kind text not null default 'text' check (kind in ('text','image','video','audio','sticker','post','call')),
  add column media_path text not null default '',
  add column post_id uuid references public.posts(id) on delete set null,
  add column reply_to uuid references public.messages(id) on delete set null,
  add column once boolean not null default false,
  add column opened_at timestamptz, add column read_at timestamptz,
  add constraint messages_body_check check (char_length(body) <= 1000 and (kind <> 'text' or char_length(body) >= 1));

create table public.admins (user_id uuid primary key references public.profiles(id) on delete cascade);
create table public.views (post_id uuid references public.posts(id) on delete cascade,
  user_id uuid references public.profiles(id) on delete cascade, created_at timestamptz not null default now(), primary key (post_id, user_id));
create table public.notifications (id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  actor uuid not null references public.profiles(id) on delete cascade,
  type text not null, post_id uuid references public.posts(id) on delete cascade,
  body text not null default '', read boolean not null default false, created_at timestamptz not null default now());
create index on public.notifications (user_id, created_at desc);
create table public.notes (user_id uuid primary key references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 60), created_at timestamptz not null default now());
create table public.chat_prefs (user_id uuid references public.profiles(id) on delete cascade,
  other_id uuid references public.profiles(id) on delete cascade, pinned boolean not null default false,
  archived boolean not null default false, cleared_at timestamptz, primary key (user_id, other_id));
create table public.message_hides (user_id uuid references public.profiles(id) on delete cascade,
  message_id uuid references public.messages(id) on delete cascade, primary key (user_id, message_id));
create table public.signals (id uuid primary key default gen_random_uuid(),
  sender uuid not null references public.profiles(id) on delete cascade,
  recipient uuid not null references public.profiles(id) on delete cascade,
  type text not null check (type in ('offer','answer','ice','end','busy')),
  data jsonb not null default '{}' check (pg_column_size(data) < 60000), created_at timestamptz not null default now());

-- دوال
create function public.is_admin() returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from admins where user_id=auth.uid()) $$;
create function public.is_active(who uuid) returns boolean language sql stable security definer set search_path = public as
$$ select not coalesce((select suspended from profiles where id=who), false) $$;
create or replace function public.can_see(who uuid) returns boolean language sql stable security definer set search_path = public as
$$ select who = auth.uid() or (is_active(who) and not is_blocked(auth.uid(), who)
   and (not (select is_private from profiles where id=who) or follows_active(auth.uid(), who))) $$;
create function public.user_sees(viewer uuid, author uuid) returns boolean language sql stable security definer set search_path = public as
$$ select viewer=author or (not is_blocked(viewer, author) and (not (select is_private from profiles where id=author) or follows_active(viewer, author))) $$;

create function public.notify(to_id uuid, from_id uuid, t text, p uuid, b text) returns void language sql security definer set search_path = public as
$$ insert into notifications(user_id,actor,type,post_id,body) select to_id,from_id,t,p,left(b,140)
   where to_id is not null and to_id<>from_id and not is_blocked(to_id,from_id) $$;
revoke execute on function public.notify(uuid,uuid,text,uuid,text) from public, anon, authenticated;

create function public.on_follow_note() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op='INSERT' then perform notify(new.following, new.follower, case when new.status='pending' then 'request' else 'follow' end, null, '');
  elsif tg_op='UPDATE' and old.status='pending' and new.status='active' then
    update notifications set type='follow' where user_id=new.following and actor=new.follower and type='request';
    perform notify(new.follower, new.following, 'accepted', null, '');
  elsif tg_op='DELETE' then delete from notifications where user_id=old.following and actor=old.follower and type in ('follow','request');
  end if;
  return null;
end $$;
create trigger t_follow_note after insert or update or delete on public.follows for each row execute function public.on_follow_note();

create function public.on_like_note() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op='INSERT' then perform notify((select author from posts where id=new.post_id), new.user_id, 'like', new.post_id, '');
  else delete from notifications where actor=old.user_id and post_id=old.post_id and type='like'; end if;
  return null;
end $$;
create trigger t_like_note after insert or delete on public.likes for each row execute function public.on_like_note();

create function public.mention(txt text, from_id uuid, p uuid, author uuid) returns void language sql security definer set search_path = public as
$$ select notify(pr.id, from_id, 'mention', p, txt) from profiles pr
   where pr.username in (select distinct lower(rtrim(m[1],'.')) from regexp_matches(txt, '@([A-Za-z0-9_.]{3,20})', 'g') m limit 10)
   and user_sees(pr.id, author) $$;
revoke execute on function public.mention(text,uuid,uuid,uuid) from public, anon, authenticated;

create function public.on_comment_note() returns trigger language plpgsql security definer set search_path = public as $$
declare owner uuid := (select author from posts where id=new.post_id);
begin
  perform notify(owner, new.author, 'comment', new.post_id, new.body);
  if new.parent is not null then
    perform notify((select author from comments where id=new.parent and author<>owner), new.author, 'reply', new.post_id, new.body);
  end if;
  perform mention(new.body, new.author, new.post_id, owner);
  return null;
end $$;
create trigger t_comment_note after insert on public.comments for each row execute function public.on_comment_note();
create function public.on_post_note() returns trigger language plpgsql security definer set search_path = public as $$
begin perform mention(new.caption, new.author, new.id, new.author); return null; end $$;
create trigger t_post_note after insert on public.posts for each row execute function public.on_post_note();
create function public.on_view() returns trigger language plpgsql security definer set search_path = public as $$
begin update posts set view_count=view_count+1 where id=new.post_id; return null; end $$;
create trigger t_view after insert on public.views for each row execute function public.on_view();

create function public.mark_read(other uuid) returns void language sql security definer set search_path = public as
$$ update messages set read_at=now() where recipient=auth.uid() and sender=other and read_at is null and mfa_ok() $$;
create function public.open_once(msg uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  update messages set opened_at=now() where id=msg and recipient=auth.uid() and once and opened_at is null and mfa_ok();
  if not found then raise exception 'already opened'; end if;
end $$;
create function public.suggestions() returns table(id uuid, mutual bigint) language sql stable security definer set search_path = public as
$$ select p.id, (select count(*) from follows a join follows b on b.follower=a.following and b.following=p.id and b.status='active'
                 where a.follower=auth.uid() and a.status='active') as mutual
   from profiles p where mfa_ok() and p.id<>auth.uid() and not p.suspended and not is_blocked(auth.uid(), p.id)
     and not exists(select 1 from follows f where f.follower=auth.uid() and f.following=p.id)
   order by mutual desc, p.created_at desc limit 12 $$;
create function public.set_suspended(who uuid, value boolean) returns void language plpgsql security definer set search_path = public as $$
begin
  if not (is_admin() and mfa_ok()) then raise exception 'not allowed'; end if;
  if exists(select 1 from admins where user_id=who) then raise exception 'cannot suspend admin'; end if;
  update profiles set suspended=value where id=who;
end $$;
do $$ declare f text; begin
  foreach f in array array['mark_read(uuid)','open_once(uuid)','suggestions()','set_suspended(uuid,boolean)'] loop
    execute format('revoke execute on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

-- الصلاحيات
revoke all on public.admins, public.views, public.notifications, public.notes, public.chat_prefs, public.message_hides, public.signals from anon, authenticated;
grant select on public.admins to authenticated;
grant select, insert on public.views to authenticated;
grant select, delete, update (read) on public.notifications to authenticated;
grant select, insert, update, delete on public.notes, public.chat_prefs, public.message_hides to authenticated;
grant select, insert, delete on public.signals to authenticated;
grant insert (overlays, frame) on public.posts to authenticated;
grant insert (parent) on public.comments to authenticated;
grant insert (user_id) on public.reports to authenticated;
grant select, delete on public.reports to authenticated;
grant insert (id, kind, media_path, post_id, reply_to, once) on public.messages to authenticated;

do $$ declare t text; begin
  foreach t in array array['admins','views','notifications','notes','chat_prefs','message_hides','signals'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy mfa on public.%I as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok())', t);
  end loop;
  foreach t in array array['posts','comments','messages','notes','signals'] loop
    execute format('create policy active_only on public.%I as restrictive for insert to authenticated with check (public.is_active(auth.uid()))', t);
  end loop;
end $$;

create policy a_sel on public.admins for select to authenticated using (user_id=auth.uid());
create policy v_sel on public.views for select to authenticated using (
  user_id=auth.uid() or exists(select 1 from public.posts p where p.id=post_id and p.author=auth.uid()));
create policy v_ins on public.views for insert to authenticated with check (
  user_id=auth.uid() and exists(select 1 from public.posts p where p.id=post_id and p.author<>auth.uid()));
create policy n_sel on public.notifications for select to authenticated using (user_id=auth.uid());
create policy n_upd on public.notifications for update to authenticated using (user_id=auth.uid()) with check (user_id=auth.uid());
create policy n_del on public.notifications for delete to authenticated using (user_id=auth.uid());
create policy nt_sel on public.notes for select to authenticated using (user_id=auth.uid() or
  (created_at > now() - interval '24 hours' and public.follows_active(auth.uid(), user_id) and not public.is_blocked(auth.uid(), user_id)));
create policy nt_all on public.notes for all to authenticated using (user_id=auth.uid()) with check (user_id=auth.uid());
create policy cp_all on public.chat_prefs for all to authenticated using (user_id=auth.uid()) with check (user_id=auth.uid());
create policy mh_all on public.message_hides for all to authenticated using (user_id=auth.uid()) with check (user_id=auth.uid());
create policy sg_sel on public.signals for select to authenticated using (recipient=auth.uid());
create policy sg_ins on public.signals for insert to authenticated with check (sender=auth.uid() and public.can_message(recipient));
create policy sg_del on public.signals for delete to authenticated using (auth.uid() in (sender, recipient));

drop policy c_ins on public.comments;
create policy c_ins on public.comments for insert to authenticated with check (
  author=auth.uid() and exists(select 1 from public.posts p where p.id=post_id) and public.can_comment(post_id)
  and (parent is null or exists(select 1 from public.comments c where c.id=parent and c.post_id=comments.post_id)));
drop policy m_ins on public.messages;
create policy m_ins on public.messages for insert to authenticated with check (
  sender=auth.uid() and public.can_message(recipient) and (media_path='' or media_path like auth.uid()::text || '/%'));

-- الإشراف: يرى المشرف المنشورات المبلّغ عنها فقط
create policy r_sel on public.reports for select to authenticated using (public.is_admin());
create policy r_del on public.reports for delete to authenticated using (public.is_admin());
create policy po_mod_sel on public.posts for select to authenticated using (public.is_admin() and exists(select 1 from public.reports r where r.post_id=posts.id));
create policy po_mod_del on public.posts for delete to authenticated using (public.is_admin() and exists(select 1 from public.reports r where r.post_id=posts.id));
create policy qfy_mod_del on storage.objects for delete to authenticated using (
  bucket_id='media' and public.is_admin() and exists(select 1 from public.posts p join public.reports r on r.post_id=p.id where p.media_path=objects.name));

-- ملفات المحادثة: لطرفيها فقط، والمؤقتة دقيقة واحدة بعد فتحها
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values ('chat','chat',false,26214400,
  array['image/jpeg','image/png','image/webp','video/mp4','video/webm','video/quicktime','audio/webm','audio/mp4','audio/ogg','audio/mpeg']);
create policy chat_up on storage.objects for insert to authenticated with check (bucket_id='chat' and (storage.foldername(name))[1]=auth.uid()::text);
create policy chat_del on storage.objects for delete to authenticated using (bucket_id='chat' and (storage.foldername(name))[1]=auth.uid()::text);
create policy chat_read on storage.objects for select to authenticated using (bucket_id='chat' and (
  (storage.foldername(name))[1]=auth.uid()::text or exists(select 1 from public.messages m where m.media_path=objects.name
    and m.recipient=auth.uid() and (not m.once or m.opened_at > now() - interval '1 minute'))));

-- التحديث الفوري
do $$ declare t text; begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime') then
    foreach t in array array['messages','notifications','signals'] loop
      execute format('alter publication supabase_realtime add table public.%I', t);
    end loop;
  end if;
end $$;
commit;
