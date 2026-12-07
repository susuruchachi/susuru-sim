-- Susuru Sim: 乗り物の同期に使うテーブルと置き場所。
-- Supabase の管理画面 > SQL Editor に全部貼って Run を 1 回押すだけ。
-- データは行ごとの権限 (RLS) で、ログインした本人のものしか読み書きできない。

create table if not exists public.vehicles (
  id text primary key,
  owner uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name text,
  kind text,
  rev integer not null default 0,
  updated bigint not null default 0,
  deleted boolean not null default false,
  data jsonb not null
);
alter table public.vehicles enable row level security;
-- 新しいプロジェクトは表の権限が自動で付かないことがあるので、ログインした人に付ける (中身は下の RLS で本人のものだけ)
grant select, insert, update, delete on public.vehicles to authenticated;
drop policy if exists "own vehicles" on public.vehicles;
create policy "own vehicles" on public.vehicles for all to authenticated
  using (owner = auth.uid()) with check (owner = auth.uid());

-- モデルの本体 (非公開、1 ファイル 50 MB まで = 無料枠の上限)
insert into storage.buckets (id, name, public, file_size_limit)
  values ('models', 'models', false, 52428800)
  on conflict (id) do nothing;
drop policy if exists "own models select" on storage.objects;
drop policy if exists "own models insert" on storage.objects;
drop policy if exists "own models update" on storage.objects;
create policy "own models select" on storage.objects for select to authenticated
  using (bucket_id = 'models' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "own models insert" on storage.objects for insert to authenticated
  with check (bucket_id = 'models' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "own models update" on storage.objects for update to authenticated
  using (bucket_id = 'models' and (storage.foldername(name))[1] = auth.uid()::text);
