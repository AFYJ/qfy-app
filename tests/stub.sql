create role anon; create role authenticated;
create schema auth; create schema storage;
create table auth.users(id uuid primary key);
alter table auth.users add column email text;
create table auth.sessions(id uuid primary key, user_id uuid, created_at timestamptz default now(), updated_at timestamptz, refreshed_at timestamp, user_agent text, ip inet);
create table auth.mfa_factors(user_id uuid, status text);
create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('req.jwt',true),''),'{}')::jsonb $$;
create function auth.uid() returns uuid language sql stable as $$ select (auth.jwt()->>'sub')::uuid $$;
create table storage.buckets(id text primary key,name text,public bool,file_size_limit bigint,allowed_mime_types text[]);
create table storage.objects(bucket_id text,name text);
alter table storage.objects enable row level security;
create function storage.foldername(n text) returns text[] language sql immutable as $$ select (string_to_array(n,'/'))[1:array_length(string_to_array(n,'/'),1)-1] $$;
grant usage on schema auth, storage, public to authenticated, anon;
grant select,insert,delete on storage.objects to authenticated;
-- بديل مبسط لخدمة Realtime
create schema realtime;
create table realtime.messages(topic text, event text, payload jsonb, extension text default 'broadcast');
alter table realtime.messages enable row level security;
create function realtime.topic() returns text language sql stable as $$ select current_setting('realtime.topic', true) $$;
create function realtime.send(payload jsonb, event text, topic text, private boolean) returns void language sql security definer as
$$ insert into realtime.messages(topic,event,payload) values (topic,event,payload) $$;
grant usage on schema realtime to authenticated;
grant select, insert on realtime.messages to authenticated;
-- بديل مبسط لإضافة pg_net
create schema net;
create table net.requests(body jsonb, headers jsonb);
create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 1000) returns bigint language sql security definer as
$$ insert into net.requests values (body, headers); select 1::bigint $$;
