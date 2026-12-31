-- تحديث 11: غلاف القصص المميزة وترتيبها
alter table public.highlights add column if not exists cover uuid, add column if not exists position int not null default 0;
grant update (title, cover, position) on public.highlights to authenticated;
