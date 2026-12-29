-- QFY تحديث 6: إشعارات والتطبيق مغلق. تشغّله خطوة GitHub تلقائياً بعد تفعيل pg_net
create table if not exists public.private_config (key text primary key, value text not null);
revoke all on public.private_config from anon, authenticated;
alter table public.private_config enable row level security;
insert into public.private_config values ('push_secret', replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')) on conflict (key) do nothing;

create table if not exists public.push_tokens (token text primary key check (char_length(token) < 4096), user_id uuid not null references public.profiles(id) on delete cascade, updated_at timestamptz not null default now());
revoke all on public.push_tokens from anon, authenticated;
alter table public.push_tokens enable row level security;

create or replace function public.register_push(t text) returns void language sql security definer set search_path = public as $$
  delete from push_tokens where user_id = auth.uid() and updated_at < now() - interval '90 days';
  insert into push_tokens(token, user_id) select t, auth.uid() where auth.uid() is not null and mfa_ok()
  on conflict (token) do update set user_id = excluded.user_id, updated_at = now();
$$;
revoke all on function public.register_push(text) from public, anon;
grant execute on function public.register_push(text) to authenticated;

create or replace function public.send_push(to_id uuid, title text, body text, tag text) returns void language plpgsql security definer set search_path = public as $$
declare list jsonb;
begin
  select jsonb_agg(token) into list from (select token from push_tokens where user_id = to_id order by updated_at desc limit 5) t;
  if list is null then return; end if;
  perform net.http_post(
    url := 'https://dlmvzwiovbuiirhbhalo.supabase.co/functions/v1/push',
    body := jsonb_build_object('tokens', list, 'title', title, 'body', left(body, 140), 'tag', tag),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', (select value from private_config where key = 'push_secret')));
exception when others then null;
end $$;
revoke all on function public.send_push(uuid, text, text, text) from public, anon, authenticated;

create or replace function public.on_message_push() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from chat_prefs where user_id = new.recipient and other_id = new.sender and muted) then
    perform send_push(new.recipient, (select username from profiles where id = new.sender),
      case new.kind when 'image' then '📷 صورة' when 'video' then '🎬 فيديو' when 'audio' then '🎤 رسالة صوتية' when 'post' then '↗ منشور' else new.body end,
      new.sender::text);
  end if;
  return null;
exception when others then return null;
end $$;
drop trigger if exists t_message_fcm on public.messages;
create trigger t_message_fcm after insert on public.messages for each row execute function public.on_message_push();

create or replace function public.on_call_push() returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform send_push(new.recipient, (select username from profiles where id = new.sender),
    case when new.data->>'video' = 'true' then '📹 مكالمة فيديو واردة، اضغط للرد' else '📞 مكالمة صوتية واردة، اضغط للرد' end, new.sender::text);
  return null;
exception when others then return null;
end $$;
drop trigger if exists t_call_fcm on public.signals;
create trigger t_call_fcm after insert on public.signals for each row when (new.type = 'offer') execute function public.on_call_push();

create or replace function public.on_activity_push() returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform send_push(new.user_id, 'Take time', (select username from profiles where id = new.actor) || ' ' ||
    case new.type when 'like' then 'أعجبه منشورك' when 'comment' then 'علّق: ' || new.body when 'reply' then 'رد على تعليقك: ' || new.body
      when 'follow' then 'بدأ بمتابعتك' when 'request' then 'يطلب متابعتك' when 'accepted' then 'قبل طلب متابعتك' when 'mention' then 'أشار إليك' else 'تفاعل معك' end,
    'activity');
  return null;
exception when others then return null;
end $$;
drop trigger if exists t_activity_fcm on public.notifications;
create trigger t_activity_fcm after insert on public.notifications for each row execute function public.on_activity_push();
