-- تحديث 9: قائمة المحادثات كاملة، وحذف المشرف لكل ملفات المنشور
create index if not exists messages_from_time on public.messages (sender, created_at desc);
create index if not exists messages_to_time on public.messages (recipient, created_at desc);

-- آخر رسالة من كل محادثة وعدد غير المقروء. تعمل بصلاحيات المستخدم فتسري عليها سياسات الجدول
create or replace function public.my_chats() returns table(peer uuid, msg jsonb, unread bigint)
language sql stable security invoker set search_path = public as $$
  with mine as (
    select m.*, case when m.sender = auth.uid() then m.recipient else m.sender end as who
    from messages m
    where (m.sender = auth.uid() or m.recipient = auth.uid())
      and not exists(select 1 from message_hides h where h.user_id = auth.uid() and h.message_id = m.id)
  ), kept as (
    select mine.* from mine left join chat_prefs p on p.user_id = auth.uid() and p.other_id = mine.who
    where p.cleared_at is null or mine.created_at > p.cleared_at
  )
  select distinct on (who) who, to_jsonb(kept) - 'who',
    count(*) filter (where recipient = auth.uid() and read_at is null) over (partition by who)
  from kept order by who, created_at desc $$;
revoke all on function public.my_chats() from public, anon;
grant execute on function public.my_chats() to authenticated;

drop policy if exists qfy_mod_del on storage.objects;
create policy qfy_mod_del on storage.objects for delete to authenticated using (
  bucket_id = 'media' and public.is_admin() and exists(select 1 from public.posts p join public.reports r on r.post_id = p.id
    where p.media_path = objects.name or p.cover_path = objects.name or p.extra_media @> array[objects.name]));
