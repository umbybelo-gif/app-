-- Portale clienti di Ciak: tabelle, permessi e archivio delle anteprime.
-- Da incollare in Supabase › SQL Editor. Si può rieseguire senza perdere dati.
--
-- PRIMA DI ESEGUIRE: sostituisci LA-TUA-EMAIL nella riga qui sotto.
-- È l'unico indirizzo che potrà pubblicare e dare accesso ai clienti.

begin;

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create table if not exists private.owners (email text primary key check (email = lower(email)));

do $$
declare indirizzo text := lower(trim('LA-TUA-EMAIL'));
begin
  if indirizzo !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Sostituisci LA-TUA-EMAIL con il tuo indirizzo, poi riesegui.';
  end if;
  insert into private.owners values (indirizzo) on conflict do nothing;
end $$;

-- ---------------------------------------------------------------- Tabelle

create table if not exists public.portal_clients (
  id uuid primary key,
  name text not null check (length(name) between 1 and 200)
);

create table if not exists public.portal_access (
  client_id uuid not null references public.portal_clients on delete cascade,
  email text not null check (email = lower(email) and length(email) between 3 and 254),
  created_at timestamptz not null default now(),
  primary key (client_id, email)
);

create table if not exists public.portal_posts (
  id uuid primary key,
  client_id uuid not null references public.portal_clients on delete cascade,
  title text not null check (length(title) <= 300),
  caption text not null default '' check (length(caption) <= 10000),
  platform text not null default '' check (length(platform) <= 60),
  publish_at timestamptz,
  status text not null,
  preview_path text unique,
  version int not null default 1,
  updated_at timestamptz not null default now()
);
create index if not exists portal_posts_client on public.portal_posts (client_id);

create table if not exists public.portal_feedback (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.portal_posts on delete cascade,
  post_version int not null,
  kind text not null check (kind in ('approved', 'changes')),
  comment text not null default '' check (length(comment) <= 2000),
  author_email text not null,
  created_at timestamptz not null default now(),
  check (kind = 'approved' or length(trim(comment)) > 0)
);
create index if not exists portal_feedback_post on public.portal_feedback (post_id);

-- ---------------------------------------------------------------- Chi sei

-- L'indirizzo di chi è entrato con il codice via email; nullo in ogni altro caso.
-- Le sessioni aperte con una password non valgono, anche se qualcuno ne avesse impostata una.
create or replace function private.verified_email() returns text
language sql stable set search_path = '' as $$
  select case when exists (
    select 1 from jsonb_array_elements(
      case jsonb_typeof(auth.jwt() -> 'amr') when 'array' then auth.jwt() -> 'amr' else '[]'::jsonb end) as m
    where m ->> 'method' in ('otp', 'magiclink')
  ) then nullif(lower(auth.jwt() ->> 'email'), '') end
$$;

create or replace function private.is_owner() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.owners where email = private.verified_email())
$$;

create or replace function private.can_see(client uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.portal_access
                 where client_id = client and email = private.verified_email())
$$;

revoke all on all functions in schema private from public, anon;

-- L'app la usa per dirti subito se sei entrato con l'indirizzo giusto.
create or replace function public.portal_is_owner() returns boolean
language sql stable set search_path = '' as $$ select private.is_owner() $$;
revoke all on function public.portal_is_owner() from public, anon;
grant execute on function public.portal_is_owner() to authenticated;

grant execute on function private.verified_email(), private.is_owner(), private.can_see(uuid) to authenticated;

-- ---------------------------------------------------------------- Regole automatiche

-- Se cambia il video o il testo, la versione sale: un'approvazione vale solo per ciò che è stato visto.
create or replace function private.post_changed() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  if tg_op = 'INSERT' then
    new.version := 1;
  elsif (new.preview_path, new.caption) is distinct from (old.preview_path, old.caption) then
    new.version := old.version + 1;
  else
    new.version := old.version;
  end if;
  return new;
end $$;

drop trigger if exists post_changed on public.portal_posts;
create trigger post_changed before insert or update on public.portal_posts
  for each row execute function private.post_changed();

-- Autore e data li decide il database, non chi scrive.
create or replace function private.feedback_added() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.author_email := private.verified_email();
  new.created_at := now();
  if (select count(*) from public.portal_feedback
      where author_email = new.author_email and created_at > now() - interval '1 hour') >= 60 then
    raise exception 'Troppi messaggi, riprova più tardi.';
  end if;
  return new;
end $$;

drop trigger if exists feedback_added on public.portal_feedback;
create trigger feedback_added before insert on public.portal_feedback
  for each row execute function private.feedback_added();

revoke all on function private.post_changed(), private.feedback_added() from public, anon, authenticated;

-- ---------------------------------------------------------------- Permessi

alter table private.owners enable row level security;
alter table public.portal_clients enable row level security;
alter table public.portal_access enable row level security;
alter table public.portal_posts enable row level security;
alter table public.portal_feedback enable row level security;

revoke all on public.portal_clients, public.portal_access, public.portal_posts, public.portal_feedback
  from public, anon, authenticated;
grant select, insert, update, delete on public.portal_clients, public.portal_access, public.portal_posts
  to authenticated;
grant select, delete on public.portal_feedback to authenticated;
grant insert (post_id, post_version, kind, comment) on public.portal_feedback to authenticated;

drop policy if exists "titolare" on public.portal_clients;
drop policy if exists "titolare" on public.portal_access;
drop policy if exists "titolare" on public.portal_posts;
drop policy if exists "titolare legge" on public.portal_feedback;
drop policy if exists "titolare elimina" on public.portal_feedback;
create policy "titolare" on public.portal_clients to authenticated
  using ((select private.is_owner())) with check ((select private.is_owner()));
create policy "titolare" on public.portal_access to authenticated
  using ((select private.is_owner())) with check ((select private.is_owner()));
create policy "titolare" on public.portal_posts to authenticated
  using ((select private.is_owner())) with check ((select private.is_owner()));
create policy "titolare legge" on public.portal_feedback for select to authenticated
  using ((select private.is_owner()));
create policy "titolare elimina" on public.portal_feedback for delete to authenticated
  using ((select private.is_owner()));

-- Il cliente legge solo il suo e scrive solo risposte alla versione attuale.
-- L'elenco degli accessi non lo vede affatto.
drop policy if exists "cliente legge" on public.portal_clients;
drop policy if exists "cliente legge" on public.portal_posts;
drop policy if exists "cliente legge" on public.portal_feedback;
drop policy if exists "cliente risponde" on public.portal_feedback;
create policy "cliente legge" on public.portal_clients for select to authenticated
  using (private.can_see(id));
create policy "cliente legge" on public.portal_posts for select to authenticated
  using (private.can_see(client_id));
create policy "cliente legge" on public.portal_feedback for select to authenticated
  using (exists (select 1 from public.portal_posts p where p.id = post_id and private.can_see(p.client_id)));
create policy "cliente risponde" on public.portal_feedback for insert to authenticated
  with check (exists (select 1 from public.portal_posts p
                      where p.id = post_id and p.version = post_version and private.can_see(p.client_id)));

-- ---------------------------------------------------------------- Anteprime video

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('previews', 'previews', false, 50000000, array['video/mp4'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
                               allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "ciak titolare" on storage.objects;
drop policy if exists "ciak cliente" on storage.objects;
create policy "ciak titolare" on storage.objects to authenticated
  using (bucket_id = 'previews' and (select private.is_owner()))
  with check (bucket_id = 'previews' and (select private.is_owner()));
-- Solo il file indicato in questo momento da un contenuto che il cliente può vedere.
create policy "ciak cliente" on storage.objects for select to authenticated
  using (bucket_id = 'previews' and exists (
    select 1 from public.portal_posts p
    where p.preview_path = storage.objects.name and private.can_see(p.client_id)));

-- ---------------------------------------------------------------- Registrazioni

-- Da attivare in Authentication › Hooks › Before User Created.
-- Chi non è stato invitato non può nemmeno creare un account.
create or replace function public.solo_invitati(event jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare indirizzo text := lower(coalesce(event -> 'user' ->> 'email', ''));
begin
  if exists (select 1 from private.owners where email = indirizzo)
     or exists (select 1 from public.portal_access where email = indirizzo) then
    return '{}'::jsonb;
  end if;
  return jsonb_build_object('error', jsonb_build_object('http_code', 403, 'message', 'Accesso non consentito'));
end $$;
revoke all on function public.solo_invitati(jsonb) from public, anon, authenticated;
grant execute on function public.solo_invitati(jsonb) to supabase_auth_admin;

commit;
