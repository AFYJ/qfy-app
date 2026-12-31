-- تحديث 10: كتم الحسابات وإخفاء المنشورات (خاصة بصاحبها وحده)
create table if not exists public.mutes (
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  muted_id uuid not null references public.profiles(id) on delete cascade,
  posts boolean not null default true,
  stories boolean not null default true,
  primary key (user_id, muted_id), check (user_id <> muted_id));
create table if not exists public.hidden_posts (
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  post_id uuid not null references public.posts(id) on delete cascade,
  primary key (user_id, post_id));
revoke all on public.mutes, public.hidden_posts from anon, authenticated;
grant select, insert, update, delete on public.mutes to authenticated;
grant select, insert, delete on public.hidden_posts to authenticated;
alter table public.mutes enable row level security;
alter table public.hidden_posts enable row level security;
drop policy if exists mfa on public.mutes;
create policy mfa on public.mutes as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok());
drop policy if exists mfa on public.hidden_posts;
create policy mfa on public.hidden_posts as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok());
drop policy if exists own on public.mutes;
create policy own on public.mutes for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists own on public.hidden_posts;
create policy own on public.hidden_posts for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
