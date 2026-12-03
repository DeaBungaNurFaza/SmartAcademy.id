-- =====================================================================
-- Smart Academy - skema database Supabase
-- Jalankan SELURUH file ini di: Supabase Dashboard > SQL Editor > New query > Run
-- Aman dijalankan ulang (idempotent).
-- =====================================================================

-- ---------- 1. PROFIL PENGGUNA ----------
create table if not exists public.profiles (
  id         uuid primary key references auth.users(id) on delete cascade,
  username   text,
  name       text not null default '',
  role       text not null default 'peserta' check (role in ('peserta','trainer','admin')),
  av         text not null default '',
  created_at timestamptz not null default now()
);

-- Fungsi bantu (security definer agar tidak memicu rekursi RLS)
create or replace function public.my_role()
returns text language sql security definer stable set search_path = public as $$
  select role from public.profiles where id = auth.uid()
$$;

create or replace function public.is_admin()
returns boolean language sql security definer stable set search_path = public as $$
  select coalesce((select role = 'admin' from public.profiles where id = auth.uid()), false)
$$;

alter table public.profiles enable row level security;

drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles for select
  using (id = auth.uid() or public.is_admin());

-- Pengguna boleh mengubah profilnya sendiri, tetapi TIDAK boleh mengubah role
drop policy if exists profiles_update_own on public.profiles;
create policy profiles_update_own on public.profiles for update
  using (id = auth.uid())
  with check (id = auth.uid() and role = public.my_role());

-- Admin boleh mengubah semua profil (termasuk role)
drop policy if exists profiles_update_admin on public.profiles;
create policy profiles_update_admin on public.profiles for update
  using (public.is_admin()) with check (public.is_admin());

-- Profil dibuat otomatis saat pendaftaran; role SELALU 'peserta'
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, username, name, role)
  values (
    new.id,
    split_part(new.email, '@', 1),
    coalesce(nullif(new.raw_user_meta_data ->> 'name', ''), split_part(new.email, '@', 1)),
    'peserta'
  )
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------- 2. KONTEN SITUS (kursus, materi, kuis, peraturan, dll) ----------
create table if not exists public.content (
  collection text not null,
  id         text not null,
  pos        int  not null default 0,
  data       jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (collection, id)
);

create or replace function public.touch_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;

drop trigger if exists content_touch on public.content;
create trigger content_touch before update on public.content
  for each row execute function public.touch_updated_at();

alter table public.content enable row level security;

drop policy if exists content_read   on public.content;
drop policy if exists content_insert on public.content;
drop policy if exists content_update on public.content;
drop policy if exists content_delete on public.content;
create policy content_read   on public.content for select using (true);                      -- publik
create policy content_insert on public.content for insert with check (public.is_admin());    -- hanya admin
create policy content_update on public.content for update using (public.is_admin()) with check (public.is_admin());
create policy content_delete on public.content for delete using (public.is_admin());

-- ---------- 3. PROGRES BELAJAR ----------
create table if not exists public.progress (
  user_id     uuid not null references auth.users(id) on delete cascade,
  material_id text not null,
  done_at     timestamptz not null default now(),
  primary key (user_id, material_id)
);
alter table public.progress enable row level security;

drop policy if exists progress_select on public.progress;
drop policy if exists progress_insert on public.progress;
drop policy if exists progress_delete on public.progress;
create policy progress_select on public.progress for select using (user_id = auth.uid() or public.is_admin());
create policy progress_insert on public.progress for insert with check (user_id = auth.uid());
create policy progress_delete on public.progress for delete using (user_id = auth.uid());

-- ---------- 4. NILAI KUIS ----------
create table if not exists public.scores (
  user_id    uuid not null references auth.users(id) on delete cascade,
  quiz_id    text not null,
  score      int  not null check (score between 0 and 100),
  updated_at timestamptz not null default now(),
  primary key (user_id, quiz_id)
);
alter table public.scores enable row level security;

drop policy if exists scores_select on public.scores;
drop policy if exists scores_insert on public.scores;
drop policy if exists scores_update on public.scores;
create policy scores_select on public.scores for select using (user_id = auth.uid() or public.is_admin());
create policy scores_insert on public.scores for insert with check (user_id = auth.uid());
create policy scores_update on public.scores for update using (user_id = auth.uid()) with check (user_id = auth.uid());

-- Nilai hanya boleh naik (nilai terbaik yang disimpan)
create or replace function public.keep_best_score()
returns trigger language plpgsql as $$
begin
  new.score = greatest(old.score, new.score);
  new.updated_at = now();
  return new;
end $$;

drop trigger if exists scores_keep_best on public.scores;
create trigger scores_keep_best before update on public.scores
  for each row execute function public.keep_best_score();

-- ---------- 5. LEADERBOARD (publik: hanya nama, foto, total poin) ----------
create or replace function public.leaderboard()
returns table (id uuid, name text, av text, pts bigint)
language sql security definer stable set search_path = public as $$
  select p.id, p.name, p.av, coalesce(sum(s.score), 0)::bigint as pts
  from public.profiles p
  left join public.scores s on s.user_id = p.id
  where p.role = 'peserta'
  group by p.id, p.name, p.av
  having coalesce(sum(s.score), 0) > 0
  order by pts desc
  limit 100
$$;
grant execute on function public.leaderboard() to anon, authenticated;

-- ---------- 6. STORAGE (gambar & PDF) ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('media', 'media', true, 10485760,
        array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- File publik bisa dibuka lewat URL. Upload: ke folder milik sendiri (nama folder = id pengguna), atau admin di mana saja.
drop policy if exists media_insert on storage.objects;
drop policy if exists media_update on storage.objects;
drop policy if exists media_delete on storage.objects;
create policy media_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'media' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));
create policy media_update on storage.objects for update to authenticated
  using (bucket_id = 'media' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));
create policy media_delete on storage.objects for delete to authenticated
  using (bucket_id = 'media' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));
