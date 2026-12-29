-- QFY تحديث 4: رسائل فورية، علامة "يكتب"، وإعداد خادم المكالمات. لا يحذف أي بيانات.
-- شغّله مرة واحدة بعد update-3.sql
begin;

create table public.app_config (key text primary key, value jsonb not null);
revoke all on public.app_config from anon, authenticated;
grant select on public.app_config to authenticated;
alter table public.app_config enable row level security;
create policy cfg_sel on public.app_config for select to authenticated using (public.mfa_ok());

-- قاعدة البيانات تدفع الرسالة فوراً إلى صاحبها. فشل الدفع لا يمنع الإرسال
create function public.push_message() returns trigger language plpgsql security definer set search_path = public as $$
declare r public.messages := case when tg_op = 'DELETE' then old else new end;
begin
  begin
    if tg_op = 'DELETE' then
      perform realtime.send(jsonb_build_object('id', r.id), 'gone', 'user:' || r.recipient, true);
      perform realtime.send(jsonb_build_object('id', r.id), 'gone', 'user:' || r.sender, true);
    else
      perform realtime.send(to_jsonb(r), 'message', 'user:' || r.recipient, true);
      if tg_op = 'UPDATE' then perform realtime.send(to_jsonb(r), 'message', 'user:' || r.sender, true); end if;
    end if;
  exception when others then null;
  end;
  return null;
end $$;
create trigger t_push_message after insert or update or delete on public.messages for each row execute function public.push_message();

create function public.push_signal() returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    perform realtime.send(to_jsonb(new), 'signal', 'user:' || new.recipient, true);
  exception when others then null;
  end;
  return null;
end $$;
create trigger t_push_signal after insert on public.signals for each row execute function public.push_signal();

-- كل شخص يستقبل قناته فقط، وقناة "يكتب" لطرفي المحادثة فقط
create policy qfy_receive on realtime.messages for select to authenticated using (
  public.mfa_ok() and (
    realtime.topic() = 'user:' || auth.uid()
    or (realtime.topic() like 'pair:%' and auth.uid()::text in (split_part(realtime.topic(), ':', 2), split_part(realtime.topic(), ':', 3)))));
create policy qfy_typing on realtime.messages for insert to authenticated with check (
  public.mfa_ok() and realtime.topic() like 'pair:%'
  and auth.uid()::text in (split_part(realtime.topic(), ':', 2), split_part(realtime.topic(), ':', 3))
  and not exists (select 1 from public.blocks b where auth.uid() in (b.blocker, b.blocked)
      and b.blocker::text in (split_part(realtime.topic(), ':', 2), split_part(realtime.topic(), ':', 3))
      and b.blocked::text in (split_part(realtime.topic(), ':', 2), split_part(realtime.topic(), ':', 3))));
commit;
