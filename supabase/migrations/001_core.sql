-- =========================================================
-- 001_core.sql — Cadence core schema + RLS (Supabase-ready)
-- =========================================================

-- ===== Extensions =====
create extension if not exists pgcrypto;   -- gen_random_uuid()
create extension if not exists vector;     -- pgvector

-- ===== Types =====
do $$
begin
  if not exists (select 1 from pg_type where typname = 'asset_platform') then
    create type asset_platform as enum ('x','linkedin','email','instagram','slides','case_study');
  end if;
end$$;

-- ===== Tables =====

-- Mirrors auth.users for app profile
create table if not exists public.users (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  name text,
  created_at timestamptz not null default now()
);

create table if not exists public.workspaces (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references public.users(id) on delete cascade,
  name text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.brand_kits (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  ref_text text,
  must_phrases text[] default '{}',
  banned_phrases text[] default '{}',
  tone jsonb default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table if not exists public.projects (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  name text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.sources (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  title text,
  lang text,
  word_count int,
  raw_uri text,
  storage_key text,
  text text,
  span_index_json jsonb,
  created_at timestamptz not null default now()
);

create table if not exists public.cma (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  brand_kit_id uuid references public.brand_kits(id) on delete set null,
  title text not null,
  tldr text not null,
  audience text[] default '{}',
  key_points text[] not null,
  cta text,
  quotes jsonb default '[]'::jsonb,     -- [{id,text,span:[s,e]}]
  version int not null default 1,
  created_at timestamptz not null default now()
);

create table if not exists public.asset_packs (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  cma_id uuid not null references public.cma(id) on delete cascade,
  status text not null default 'queued',  -- queued|ready|failed
  created_at timestamptz not null default now()
);

create table if not exists public.assets (
  id uuid primary key default gen_random_uuid(),
  asset_pack_id uuid not null references public.asset_packs(id) on delete cascade,
  platform asset_platform not null,
  content text not null,
  meta_json jsonb default '{}'::jsonb,
  citations_json jsonb default '[]'::jsonb,
  tokens_used int default 0,
  char_count int default 0,
  edits_json jsonb default '[]'::jsonb,
  created_at timestamptz not null default now()
);

create table if not exists public.metrics (
  id uuid primary key default gen_random_uuid(),
  asset_id uuid not null references public.assets(id) on delete cascade,
  generate_ms int,
  regenerate_count int default 0,
  edit_delta numeric,
  grounding_coverage numeric,
  created_at timestamptz not null default now()
);

-- Vector tables
create table if not exists public.embeddings_sources (
  source_id uuid not null references public.sources(id) on delete cascade,
  chunk_id int not null,
  embedding vector(1536),
  text text,
  span_start int,
  span_end int,
  primary key (source_id, chunk_id)
);

create table if not exists public.embeddings_brand (
  brand_kit_id uuid not null references public.brand_kits(id) on delete cascade,
  embedding vector(1536),
  text text,
  primary key (brand_kit_id)
);

-- ===== Indexes =====
create index if not exists idx_projects_workspace   on public.projects(workspace_id);
create index if not exists idx_sources_project      on public.sources(project_id);
create index if not exists idx_cma_project          on public.cma(project_id);
create index if not exists idx_assetpack_project    on public.asset_packs(project_id);
create index if not exists idx_assets_pack          on public.assets(asset_pack_id);

-- IVFFLAT vector indexes (requires 'vector' extension)
do $$
begin
  if not exists (select 1 from pg_indexes where schemaname='public' and indexname='emb_src_vec_cos') then
    create index emb_src_vec_cos on public.embeddings_sources using ivfflat (embedding vector_cosine_ops) with (lists = 100);
  end if;
  if not exists (select 1 from pg_indexes where schemaname='public' and indexname='emb_brand_vec_cos') then
    create index emb_brand_vec_cos on public.embeddings_brand using ivfflat (embedding vector_cosine_ops) with (lists = 100);
  end if;
end$$;

-- ===== RLS on =====
alter table public.users                enable row level security;
alter table public.workspaces           enable row level security;
alter table public.brand_kits           enable row level security;
alter table public.projects             enable row level security;
alter table public.sources              enable row level security;
alter table public.cma                  enable row level security;
alter table public.asset_packs          enable row level security;
alter table public.assets               enable row level security;
alter table public.metrics              enable row level security;
alter table public.embeddings_sources   enable row level security;
alter table public.embeddings_brand     enable row level security;

-- ===== Policies (drop + create) =====

-- users: self-access only
drop policy if exists users_self_select on public.users;
drop policy if exists users_self_insert on public.users;
drop policy if exists users_self_update on public.users;

create policy users_self_select on public.users
  for select
  using (id = auth.uid());

create policy users_self_insert on public.users
  for insert
  with check (id = auth.uid());

create policy users_self_update on public.users
  for update
  using (id = auth.uid())
  with check (id = auth.uid());

-- workspaces: owner full access
drop policy if exists workspaces_owner_all on public.workspaces;

create policy workspaces_owner_all on public.workspaces
  for all
  using (owner_user_id = auth.uid())
  with check (owner_user_id = auth.uid());

-- brand_kits: in owned workspaces
drop policy if exists brandkits_rw on public.brand_kits;

create policy brandkits_rw on public.brand_kits
  for all
  using (
    exists (
      select 1 from public.workspaces w
      where w.id = brand_kits.workspace_id
        and w.owner_user_id = auth.uid()
    )
  )
  with check (
    exists (
      select 1 from public.workspaces w
      where w.id = brand_kits.workspace_id
        and w.owner_user_id = auth.uid()
    )
  );

-- projects: in owned workspaces
drop policy if exists projects_rw on public.projects;

create policy projects_rw on public.projects
  for all
  using (
    exists (
      select 1 from public.workspaces w
      where w.id = projects.workspace_id
        and w.owner_user_id = auth.uid()
    )
  )
  with check (
    exists (
      select 1 from public.workspaces w
      where w.id = projects.workspace_id
        and w.owner_user_id = auth.uid()
    )
  );

-- sources: in owned projects
drop policy if exists sources_rw on public.sources;

create policy sources_rw on public.sources
  for all
  using (
    exists (
      select 1
      from public.projects p
      join public.workspaces w on w.id = p.workspace_id
      where p.id = sources.project_id
        and w.owner_user_id = auth.uid()
    )
  )
  with check (
    exists (
      select 1
      from public.projects p
      join public.workspaces w on w.id = p.workspace_id
      where p.id = sources.project_id
        and w.owner_user_id = auth.uid()
    )
  );

-- cma: in owned projects
drop policy if exists cma_rw on public.cma;

create policy cma_rw on public.cma
  for all
  using (
    exists (
      select 1
      from public.projects p
      join public.workspaces w on w.id = p.workspace_id
      where p.id = cma.project_id
        and w.owner_user_id = auth.uid()
    )
  )
  with check (
    exists (
      select 1
      from public.projects p
      join public.workspaces w on w.id = p.workspace_id
      where p.id = cma.project_id
        and w.owner_user_id = auth.uid()
    )
  );

-- asset_packs: in owned projects
drop policy if exists assetpacks_rw on public.asset_packs;

create policy assetpacks_rw on public.asset_packs
  for all
  using (
    exists (
      select 1
      from public.projects p
      join public.workspaces w on w.id = p.workspace_id
      where p.id = asset_packs.project_id
        and w.owner_user_id = auth.uid()
    )
  )
  with check (
    exists (
      select 1
      from public.projects p
      join public.workspaces w on w.id = p.workspace_id
      where p.id = asset_packs.project_id
        and w.owner_user_id = auth.uid()
    )
  );

-- assets: via pack -> project -> workspace
drop policy if exists assets_rw on public.assets;

create policy assets_rw on public.assets
  for all
  using (
    exists (
      select 1
      from public.asset_packs ap
      join public.projects p on p.id = ap.project_id
      join public.workspaces w on w.id = p.workspace_id
      where ap.id = assets.asset_pack_id
        and w.owner_user_id = auth.uid()
    )
  )
  with check (
    exists (
      select 1
      from public.asset_packs ap
      join public.projects p on p.id = ap.project_id
      join public.workspaces w on w.id = p.workspace_id
      where ap.id = assets.asset_pack_id
        and w.owner_user_id = auth.uid()
    )
  );

-- metrics: via asset -> pack -> project -> workspace
drop policy if exists metrics_rw on public.metrics;

create policy metrics_rw on public.metrics
  for all
  using (
    exists (
      select 1
      from public.assets a
      join public.asset_packs ap on ap.id = a.asset_pack_id
      join public.projects p on p.id = ap.project_id
      join public.workspaces w on w.id = p.workspace_id
      where a.id = metrics.asset_id
        and w.owner_user_id = auth.uid()
    )
  )
  with check (
    exists (
      select 1
      from public.assets a
      join public.asset_packs ap on ap.id = a.asset_pack_id
      join public.projects p on p.id = ap.project_id
      join public.workspaces w on w.id = p.workspace_id
      where a.id = metrics.asset_id
        and w.owner_user_id = auth.uid()
    )
  );

-- embeddings_sources: via source -> project -> workspace
drop policy if exists emb_sources_rw on public.embeddings_sources;

create policy emb_sources_rw on public.embeddings_sources
  for all
  using (
    exists (
      select 1
      from public.sources s
      join public.projects p on p.id = s.project_id
      join public.workspaces w on w.id = p.workspace_id
      where s.id = embeddings_sources.source_id
        and w.owner_user_id = auth.uid()
    )
  )
  with check (
    exists (
      select 1
      from public.sources s
      join public.projects p on p.id = s.project_id
      join public.workspaces w on w.id = p.workspace_id
      where s.id = embeddings_sources.source_id
        and w.owner_user_id = auth.uid()
    )
  );

-- embeddings_brand: via brand_kit -> workspace
drop policy if exists emb_brand_rw on public.embeddings_brand;

create policy emb_brand_rw on public.embeddings_brand
  for all
  using (
    exists (
      select 1
      from public.brand_kits bk
      join public.workspaces w on w.id = bk.workspace_id
      where bk.id = embeddings_brand.brand_kit_id
        and w.owner_user_id = auth.uid()
    )
  )
  with check (
    exists (
      select 1
      from public.brand_kits bk
      join public.workspaces w on w.id = bk.workspace_id
      where bk.id = embeddings_brand.brand_kit_id
        and w.owner_user_id = auth.uid()
    )
  );
