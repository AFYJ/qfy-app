-- تحديث 15: إصلاحات المراجعة النهائية

-- رمز الإشعارات مرتبط بجلسته: الجلسة المنتهية لا تصلها رسائل
alter table public.push_tokens add column if not exists session_id uuid;
create or replace function public.register_push(t text) returns void language sql security definer set search_path = public as $$
  delete from push_tokens where user_id = auth.uid() and updated_at < now() - interval '90 days';
  insert into push_tokens(token, user_id, session_id) select t, auth.uid(), nullif(auth.jwt()->>'session_id', '')::uuid where auth.uid() is not null and mfa_ok()
  on conflict (token) do update set user_id = excluded.user_id, session_id = excluded.session_id, updated_at = now();
$$;
create or replace function public.send_push(to_id uuid, title text, body text, tag text) returns void language plpgsql security definer set search_path = public as $$
declare list jsonb;
begin
  select jsonb_agg(token) into list from (select token from push_tokens p where p.user_id = to_id
    and (p.session_id is null or exists(select 1 from auth.sessions s where s.id = p.session_id)) order by updated_at desc limit 5) t;
  if list is null then return; end if;
  perform net.http_post(
    url := 'https://dlmvzwiovbuiirhbhalo.supabase.co/functions/v1/push',
    body := jsonb_build_object('tokens', list, 'title', title, 'body', left(body, 140), 'tag', tag),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', (select value from private_config where key = 'push_secret')));
exception when others then null;
end $$;

-- التنبيه عند دخول جديد يحسب الجلسات الحية فقط
create or replace function public.note_session(device text) returns void language plpgsql security definer set search_path = public as $$
declare sid uuid := nullif(auth.jwt()->>'session_id', '')::uuid; fresh boolean;
begin
  if sid is null or auth.uid() is null or not mfa_ok() then return; end if;
  insert into session_devices(session_id, user_id, device) values (sid, auth.uid(), left(coalesce(device, ''), 80)) on conflict (session_id) do nothing;
  fresh := found;
  if fresh and exists(select 1 from session_devices d join auth.sessions s on s.id = d.session_id where d.user_id = auth.uid() and d.session_id <> sid) then
    insert into notifications(user_id, actor, type, body) values (auth.uid(), auth.uid(), 'login', left(coalesce(device, ''), 80));
  end if;
end $$;

-- المحظور يختفي من قائمة المحادثات ومن الطلبات
create or replace function public.my_chats() returns table(peer uuid, msg jsonb, unread bigint)
language sql stable security invoker set search_path = public as $$
  with mine as (
    select m.*, case when m.sender = auth.uid() then m.recipient else m.sender end as who
    from messages m
    where (m.sender = auth.uid() or m.recipient = auth.uid())
      and not exists(select 1 from message_hides h where h.user_id = auth.uid() and h.message_id = m.id)
  ), kept as (
    select mine.* from mine left join chat_prefs p on p.user_id = auth.uid() and p.other_id = mine.who
    where (p.cleared_at is null or mine.created_at > p.cleared_at) and not is_blocked(auth.uid(), mine.who)
  )
  select distinct on (who) who, to_jsonb(kept) - 'who',
    count(*) filter (where recipient = auth.uid() and read_at is null) over (partition by who)
  from kept order by who, created_at desc $$;
create or replace function public.chat_requests() returns setof uuid language sql stable security invoker set search_path = public as $$
  select distinct m.sender from messages m where m.recipient = auth.uid() and not is_blocked(auth.uid(), m.sender)
    and not exists(select 1 from follows f where f.follower = auth.uid() and f.following = m.sender and f.status = 'active')
    and not exists(select 1 from messages x where x.sender = auth.uid() and x.recipient = m.sender) $$;
