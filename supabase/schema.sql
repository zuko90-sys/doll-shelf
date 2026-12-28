-- Doll Shelf: таблицы, фото и права. Выполнить один раз в Supabase: SQL Editor.
-- Гость (anon) только читает. Меняет данные только тот, кто записан в private.admins.
-- "My max" лежит в отдельной таблице, которую гостю база не отдаёт.

create schema if not exists private;

create table private.admins (user_id uuid primary key references auth.users (id) on delete cascade);
alter table private.admins enable row level security;

create function private.is_admin() returns boolean
language sql stable security definer set search_path = ''
as $$ select exists (select 1 from private.admins where user_id = (select auth.uid())) $$;

revoke all on function private.is_admin() from public;
grant usage on schema private to authenticated;
grant execute on function private.is_admin() to authenticated;

create table public.dolls (
  id text primary key,
  data jsonb not null check (jsonb_typeof(data) = 'object' and not data ? 'max')
);
create table public.dolls_private (
  id text primary key references public.dolls (id) on delete cascade,
  max text not null
);
create table public.site (
  id text primary key check (id in ('row', 'look')),
  data jsonb not null
);

alter table public.dolls enable row level security;
alter table public.dolls_private enable row level security;
alter table public.site enable row level security;

revoke all on public.dolls, public.dolls_private, public.site from anon, authenticated;
grant select on public.dolls, public.site to anon;
grant select, insert, update, delete on public.dolls, public.dolls_private, public.site to authenticated;

create policy "read dolls" on public.dolls for select to anon, authenticated using (true);
create policy "read site" on public.site for select to anon, authenticated using (true);
create policy "admin dolls" on public.dolls for all to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "admin max" on public.dolls_private for all to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "admin site" on public.site for all to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));

-- Сайт спрашивает, показывать ли кнопки правки.
create function public.am_admin() returns boolean
language sql stable set search_path = '' as $$ select private.is_admin() $$;

-- Запись куклы одним запросом: "max" уходит в закрытую таблицу.
create function public.save_doll(d jsonb) returns void
language plpgsql set search_path = '' as $$
begin
  insert into public.dolls (id, data) values (d ->> 'id', d - 'max')
    on conflict (id) do update set data = excluded.data;
  if coalesce(d ->> 'max', '') = '' then
    delete from public.dolls_private where id = d ->> 'id';
  else
    insert into public.dolls_private (id, max) values (d ->> 'id', d ->> 'max')
      on conflict (id) do update set max = excluded.max;
  end if;
end $$;

revoke all on function public.am_admin(), public.save_doll(jsonb) from public, anon;
grant execute on function public.am_admin(), public.save_doll(jsonb) to authenticated;

-- Фото: смотреть по ссылке может любой, загружать и удалять только админ.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('photos', 'photos', true, 5242880, array['image/jpeg', 'image/png']);

create policy "admin photos" on storage.objects for all to authenticated
  using (bucket_id = 'photos' and (select private.is_admin()))
  with check (bucket_id = 'photos' and (select private.is_admin()));
