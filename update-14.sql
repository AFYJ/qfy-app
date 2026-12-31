-- تحديث 14: الأجهزة والجلسات، تنبيه الدخول الجديد، الملاحظات، الحد من الإغراق
create table if not exists public.session_devices (
  session_id uuid primary key, user_id uuid not null references public.profiles(id) on delete cascade,
  device text not null default '', created_at timestamptz not null default now());
revoke all on public.session_devices from anon, authenticated;
alter table public.session_devices enable row level security;

-- يسجل جهاز الجلسة الحالية، وينبّه إن كانت دخولاً جديداً وللحساب أجهزة أخرى
create or replace function public.note_session(device text) returns void language plpgsql security definer set search_path = public as $$
declare sid uuid := nullif(auth.jwt()->>'session_id', '')::uuid; fresh boolean;
begin
  if sid is null or auth.uid() is null or not mfa_ok() then return; end if;
  insert into session_devices(session_id, user_id, device) values (sid, auth.uid(), left(coalesce(device, ''), 80)) on conflict (session_id) do nothing;
  fresh := found;
  if fresh and exists(select 1 from session_devices s where s.user_id = auth.uid() and s.session_id <> sid) then
    insert into notifications(user_id, actor, type, body) values (auth.uid(), auth.uid(), 'login', left(coalesce(device, ''), 80));
  end if;
end $$;

create or replace function public.my_sessions() returns table(id uuid, device text, ip text, seen timestamptz, current boolean)
language sql stable security definer set search_path = public as $$
  select s.id, coalesce(d.device, ''), coalesce(host(s.ip), ''), coalesce(s.refreshed_at at time zone 'utc', s.updated_at, s.created_at),
    s.id::text = coalesce(auth.jwt()->>'session_id', '')
  from auth.sessions s left join session_devices d on d.session_id = s.id
  where s.user_id = auth.uid() and public.mfa_ok() order by 4 desc limit 30 $$;

create or replace function public.end_session(sid uuid) returns void language sql security definer set search_path = public as $$
  delete from auth.sessions where id = sid and user_id = auth.uid() and public.mfa_ok() $$;
revoke all on function public.note_session(text), public.my_sessions(), public.end_session(uuid) from public, anon;
grant execute on function public.note_session(text), public.my_sessions(), public.end_session(uuid) to authenticated;

create table if not exists public.feedback (id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('problem', 'idea')), body text not null check (char_length(body) between 5 and 1000),
  created_at timestamptz not null default now());
revoke all on public.feedback from anon, authenticated;
grant insert (kind, body), select, delete on public.feedback to authenticated;
alter table public.feedback enable row level security;
drop policy if exists mfa on public.feedback;
create policy mfa on public.feedback as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok());
drop policy if exists fb_ins on public.feedback;
create policy fb_ins on public.feedback for insert to authenticated with check (user_id = auth.uid());
drop policy if exists fb_sel on public.feedback;
create policy fb_sel on public.feedback for select to authenticated using (public.is_admin());
drop policy if exists fb_del on public.feedback;
create policy fb_del on public.feedback for delete to authenticated using (public.is_admin());

-- الحد من الإغراق: عدد أقصى لكل حساب في مدة
create table if not exists public.rate_hits (user_id uuid not null, what text not null, at timestamptz not null default now());
create index if not exists rate_hits_idx on public.rate_hits (user_id, what, at);
revoke all on public.rate_hits from anon, authenticated;
alter table public.rate_hits enable row level security;
create or replace function public.throttle() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;
  delete from rate_hits where user_id = auth.uid() and what = tg_table_name and at < now() - tg_argv[1]::interval;
  if (select count(*) from rate_hits where user_id = auth.uid() and what = tg_table_name) >= tg_argv[0]::int then
    raise exception 'rate_limit';
  end if;
  insert into rate_hits(user_id, what) values (auth.uid(), tg_table_name);
  return new;
end $$;
do $$ declare r record; begin
  for r in select * from (values ('comments', 30, '1 minute'), ('messages', 80, '1 minute'), ('likes', 150, '1 minute'),
      ('follows', 60, '1 minute'), ('posts', 60, '1 hour'), ('reports', 30, '1 day'), ('feedback', 10, '1 day')) v(t, n, w) loop
    execute format('drop trigger if exists t_throttle on public.%I', r.t);
    execute format('create trigger t_throttle before insert on public.%I for each row execute function public.throttle(%L, %L)', r.t, r.n, r.w);
  end loop;
end $$;

create or replace function public.on_activity_push() returns trigger language plpgsql security definer set search_path = public as $$
declare w notify_prefs; story boolean;
begin
  if new.type = 'login' then
    perform send_push(new.user_id, 'Take time', 'تسجيل دخول جديد إلى حسابك: ' || new.body, 'login');
    return null;
  end if;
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
