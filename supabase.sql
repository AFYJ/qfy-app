-- QFY: شغّل هذا الملف كاملاً مرة واحدة في Supabase > SQL Editor

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null unique check (username ~ '^[a-z0-9_.]{3,20}$'),
  name text not null default '' check (char_length(name) <= 50),
  bio text not null default '' check (char_length(bio) <= 150),
  link text not null default '' check (link = '' or link ~* '^https?://'),
  avatar text not null default '',
  is_private boolean not null default false,
  comments_from text not null default 'everyone' check (comments_from in ('everyone','followers','none')),
  messages_from text not null default 'everyone' check (messages_from in ('everyone','followers','none')),
  hide_likes boolean not null default false,
  created_at timestamptz not null default now()
);
create table public.follows (
  follower uuid references public.profiles(id) on delete cascade,
  following uuid references public.profiles(id) on delete cascade,
  status text not null check (status in ('active','pending')),
  created_at timestamptz not null default now(),
  primary key (follower, following), check (follower <> following)
);
create table public.blocks (
  blocker uuid references public.profiles(id) on delete cascade,
  blocked uuid references public.profiles(id) on delete cascade,
  primary key (blocker, blocked)
);
create table public.posts (
  id uuid primary key default gen_random_uuid(),
  author uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('post','reel','story')),
  media_path text not null, media_type text not null check (media_type in ('image','video')),
  caption text not null default '' check (char_length(caption) <= 2200),
  location text not null default '', look text not null default '',
  tags text[] not null default '{}',
  comments_off boolean not null default false, archived boolean not null default false,
  like_count int not null default 0, comment_count int not null default 0,
  created_at timestamptz not null default now()
);
create index on public.posts (author, created_at desc);
create index on public.posts using gin (tags);
create table public.likes (
  post_id uuid references public.posts(id) on delete cascade,
  user_id uuid references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(), primary key (post_id, user_id)
);
create table public.saves (
  post_id uuid references public.posts(id) on delete cascade,
  user_id uuid references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(), primary key (post_id, user_id)
);
create table public.comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  author uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create table public.messages (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null references public.profiles(id) on delete cascade,
  recipient uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now()
);
create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter uuid not null references public.profiles(id) on delete cascade,
  post_id uuid references public.posts(id) on delete cascade,
  reason text not null, created_at timestamptz not null default now()
);

-- دوال الخصوصية
create function public.is_blocked(a uuid, b uuid) returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from blocks where (blocker=a and blocked=b) or (blocker=b and blocked=a)) $$;
create function public.blocked_me(who uuid) returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from blocks where blocker=who and blocked=auth.uid()) $$;
create function public.follows_active(a uuid, b uuid) returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from follows where follower=a and following=b and status='active') $$;
create function public.can_see(who uuid) returns boolean language sql stable security definer set search_path = public as
$$ select who = auth.uid() or (not is_blocked(auth.uid(), who)
   and (not (select is_private from profiles where id=who) or follows_active(auth.uid(), who))) $$;
create function public.can_comment(p uuid) returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from posts po join profiles pr on pr.id=po.author where po.id=p and (po.author=auth.uid()
   or (not po.comments_off and (pr.comments_from='everyone'
       or (pr.comments_from='followers' and follows_active(auth.uid(), po.author)))))) $$;
create function public.can_message(who uuid) returns boolean language sql stable security definer set search_path = public as
$$ select not is_blocked(auth.uid(), who) and exists(select 1 from profiles where id=who and
   (messages_from='everyone' or (messages_from='followers' and follows_active(auth.uid(), who)))) $$;
-- من فعّل التحقق بخطوتين لا يصل إلى البيانات قبل إدخال الرمز
create function public.mfa_ok() returns boolean language sql stable security definer set search_path = public as
$$ select coalesce(auth.jwt()->>'aal','aal1')='aal2'
   or not exists(select 1 from auth.mfa_factors where user_id=auth.uid() and status='verified') $$;

-- المحفزات
create function public.on_block() returns trigger language plpgsql security definer set search_path = public as $$
begin delete from follows where (follower=new.blocker and following=new.blocked) or (follower=new.blocked and following=new.blocker); return new; end $$;
create trigger t_block after insert on public.blocks for each row execute function public.on_block();
create function public.on_public() returns trigger language plpgsql security definer set search_path = public as $$
begin if old.is_private and not new.is_private then update follows set status='active' where following=new.id; end if; return new; end $$;
create trigger t_public after update on public.profiles for each row execute function public.on_public();
create function public.on_count() returns trigger language plpgsql security definer set search_path = public as $$
declare pid uuid := case when tg_op='INSERT' then new.post_id else old.post_id end;
        d int := case when tg_op='INSERT' then 1 else -1 end;
begin
  if tg_table_name='likes' then update posts set like_count=like_count+d where id=pid;
  else update posts set comment_count=comment_count+d where id=pid; end if;
  return null;
end $$;
create trigger t_likes after insert or delete on public.likes for each row execute function public.on_count();
create trigger t_comments after insert or delete on public.comments for each row execute function public.on_count();

create function public.delete_account() returns void language plpgsql security definer set search_path = public as $$
begin if not mfa_ok() then raise exception 'mfa required'; end if; delete from auth.users where id=auth.uid(); end $$;
revoke execute on function public.delete_account() from public, anon;
grant execute on function public.delete_account() to authenticated;

-- الصلاحيات: الزائر غير المسجل لا يرى شيئاً
revoke all on all tables in schema public from anon, authenticated;
grant select, delete on public.profiles, public.follows, public.blocks, public.posts, public.likes,
  public.saves, public.comments, public.messages to authenticated;
grant insert (id, username, name), update (username, name, bio, link, avatar, is_private, comments_from, messages_from, hide_likes) on public.profiles to authenticated;
grant insert (follower, following, status), update (status) on public.follows to authenticated;
grant insert on public.blocks, public.likes, public.saves to authenticated;
grant insert (id, author, kind, media_path, media_type, caption, location, look, tags, comments_off),
  update (caption, location, tags, comments_off, archived) on public.posts to authenticated;
grant insert (post_id, author, body) on public.comments to authenticated;
grant insert (sender, recipient, body) on public.messages to authenticated;
grant insert (reporter, post_id, reason) on public.reports to authenticated;

do $$ declare t text; begin
  foreach t in array array['profiles','follows','blocks','posts','likes','saves','comments','messages','reports'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy mfa on public.%I as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok())', t);
  end loop;
end $$;

create policy p_sel on public.profiles for select to authenticated using (not public.blocked_me(id));
create policy p_ins on public.profiles for insert to authenticated with check (id=auth.uid());
create policy p_upd on public.profiles for update to authenticated using (id=auth.uid()) with check (id=auth.uid());

create policy f_sel on public.follows for select to authenticated
  using (follower=auth.uid() or following=auth.uid() or (status='active' and public.can_see(following)));
create policy f_ins on public.follows for insert to authenticated with check (
  follower=auth.uid() and not public.is_blocked(follower, following)
  and status = (select case when is_private then 'pending' else 'active' end from public.profiles where id=following));
create policy f_upd on public.follows for update to authenticated using (following=auth.uid()) with check (following=auth.uid() and status='active');
create policy f_del on public.follows for delete to authenticated using (follower=auth.uid() or following=auth.uid());

create policy b_all on public.blocks for all to authenticated using (blocker=auth.uid()) with check (blocker=auth.uid());

create policy po_sel on public.posts for select to authenticated using (
  author=auth.uid() or (public.can_see(author) and not archived and (kind<>'story' or created_at > now() - interval '24 hours')));
create policy po_ins on public.posts for insert to authenticated with check (author=auth.uid() and media_path like auth.uid()::text || '/%');
create policy po_upd on public.posts for update to authenticated using (author=auth.uid()) with check (author=auth.uid());
create policy po_del on public.posts for delete to authenticated using (author=auth.uid());

create policy l_sel on public.likes for select to authenticated using (
  user_id=auth.uid() or exists(select 1 from public.posts p where p.id=post_id and p.author=auth.uid()));
create policy l_ins on public.likes for insert to authenticated with check (user_id=auth.uid() and exists(select 1 from public.posts p where p.id=post_id));
create policy l_del on public.likes for delete to authenticated using (user_id=auth.uid());
create policy s_all on public.saves for all to authenticated using (user_id=auth.uid())
  with check (user_id=auth.uid() and exists(select 1 from public.posts p where p.id=post_id));

create policy c_sel on public.comments for select to authenticated using (exists(select 1 from public.posts p where p.id=post_id));
create policy c_ins on public.comments for insert to authenticated with check (
  author=auth.uid() and exists(select 1 from public.posts p where p.id=post_id) and public.can_comment(post_id));
create policy c_del on public.comments for delete to authenticated using (
  author=auth.uid() or exists(select 1 from public.posts p where p.id=post_id and p.author=auth.uid()));

create policy m_sel on public.messages for select to authenticated using (auth.uid() in (sender, recipient));
create policy m_ins on public.messages for insert to authenticated with check (sender=auth.uid() and public.can_message(recipient));
create policy m_del on public.messages for delete to authenticated using (sender=auth.uid());
create policy r_ins on public.reports for insert to authenticated with check (reporter=auth.uid());

-- الملفات: media خاصة بروابط مؤقتة، avatars عامة
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('media','media',false,52428800,array['image/jpeg','image/png','image/webp','video/mp4','video/webm','video/quicktime']),
  ('avatars','avatars',true,2097152,array['image/jpeg']);
create policy qfy_mfa on storage.objects as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok());
create policy qfy_up on storage.objects for insert to authenticated
  with check (bucket_id in ('media','avatars') and (storage.foldername(name))[1]=auth.uid()::text);
create policy qfy_read on storage.objects for select to authenticated using (
  (bucket_id in ('media','avatars') and (storage.foldername(name))[1]=auth.uid()::text)
  or (bucket_id='media' and exists(select 1 from public.posts p where p.media_path = objects.name)));
create policy qfy_del on storage.objects for delete to authenticated
  using (bucket_id in ('media','avatars') and (storage.foldername(name))[1]=auth.uid()::text);
