-- Run the entire file in the Supabase SQL Editor.
-- Supports a fresh project and upgrades the former prediction_results-only migration.
begin;

create table if not exists public.profiles (
    id uuid primary key references auth.users(id) on delete cascade,
    full_name text,
    role text not null default 'researcher',
    credits integer not null default 100 check (credits >= 0),
    avatar_url text
);

create table if not exists public.projects (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    name text not null,
    description text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table if not exists public.molecules (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    project_id uuid not null references public.projects(id) on delete cascade,
    name text not null,
    smiles text not null,
    formula text,
    molecular_weight double precision,
    created_at timestamptz not null default now()
);

create table if not exists public.simulations (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    molecule_id uuid not null references public.molecules(id) on delete cascade,
    project_id uuid not null references public.projects(id) on delete cascade,
    status text not null default 'pending',
    config_json jsonb not null default '{}'::jsonb,
    result_json jsonb,
    compute_cost integer not null default 0 check (compute_cost >= 0),
    confidence_score double precision,
    created_at timestamptz not null default now(),
    started_at timestamptz,
    completed_at timestamptz
);

create table if not exists public.prediction_results (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    smiles text not null,
    molecule_name text default 'Unknown',
    formula text,
    molecular_weight real,
    properties jsonb not null,
    toxicity_screening jsonb,
    confidence real default 0,
    runtime_ms integer default 0,
    model_type text,
    status text default 'completed',
    created_at timestamptz default now()
);

-- Keep legacy prediction rows. Rows without an owner remain accessible to administrators.
alter table public.prediction_results
    add column if not exists user_id uuid references auth.users(id) on delete cascade,
    add column if not exists model_type text;
alter table public.prediction_results alter column user_id set default auth.uid();

-- Fill in columns omitted from older setup instructions.
alter table public.projects
    add column if not exists updated_at timestamptz not null default now();
alter table public.molecules
    add column if not exists created_at timestamptz not null default now();
alter table public.simulations
    add column if not exists project_id uuid references public.projects(id) on delete cascade,
    add column if not exists confidence_score double precision,
    add column if not exists created_at timestamptz not null default now(),
    add column if not exists started_at timestamptz,
    add column if not exists completed_at timestamptz;

update public.simulations as simulation
set project_id = molecule.project_id
from public.molecules as molecule
where simulation.project_id is null
  and simulation.molecule_id = molecule.id
  and simulation.user_id = molecule.user_id;

create index if not exists projects_owner_updated_idx on public.projects (user_id, updated_at desc);
create index if not exists molecules_owner_created_idx on public.molecules (user_id, created_at desc);
create index if not exists molecules_project_idx on public.molecules (project_id);
create index if not exists simulations_owner_created_idx on public.simulations (user_id, created_at desc);
create index if not exists simulations_project_idx on public.simulations (project_id);
create index if not exists simulations_molecule_idx on public.simulations (molecule_id);
create index if not exists prediction_results_owner_created_idx on public.prediction_results (user_id, created_at desc);

create or replace function public.insilico_create_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    insert into public.profiles (id, full_name, role, credits, avatar_url)
    values (
        new.id, new.raw_user_meta_data ->> 'full_name',
        'researcher', 100, new.raw_user_meta_data ->> 'avatar_url'
    )
    on conflict (id) do nothing;
    return new;
end;
$$;

drop trigger if exists insilico_create_profile on auth.users;
create trigger insilico_create_profile
    after insert on auth.users
    for each row execute function public.insilico_create_profile();
revoke execute on function public.insilico_create_profile() from public, anon, authenticated;

insert into public.profiles (id, full_name, role, credits, avatar_url)
select id, raw_user_meta_data ->> 'full_name', 'researcher', 100, raw_user_meta_data ->> 'avatar_url'
from auth.users
on conflict (id) do nothing;

create or replace function public.insilico_touch_project()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    new.updated_at := now();
    return new;
end;
$$;

drop trigger if exists insilico_touch_project on public.projects;
create trigger insilico_touch_project
    before update on public.projects
    for each row execute function public.insilico_touch_project();

alter table public.profiles enable row level security;
alter table public.projects enable row level security;
alter table public.molecules enable row level security;
alter table public.simulations enable row level security;
alter table public.prediction_results enable row level security;

-- Replace policies from earlier InSilico setups so permissive policies cannot
-- widen access. These five tables are managed by this application.
do $$
declare
    policy_record record;
begin
    for policy_record in
        select tablename, policyname from pg_policies
        where schemaname = 'public'
          and tablename in ('profiles', 'projects', 'molecules', 'simulations', 'prediction_results')
    loop
        execute format('drop policy %I on public.%I', policy_record.policyname, policy_record.tablename);
    end loop;
end;
$$;

revoke all on table public.profiles, public.projects, public.molecules,
    public.simulations, public.prediction_results from public, anon, authenticated;
grant usage on schema public to authenticated;
grant select on public.profiles, public.simulations to authenticated;
grant select, insert, delete on public.projects to authenticated;
grant update (name, description) on public.projects to authenticated;
grant select, insert on public.molecules, public.prediction_results to authenticated;

create policy profiles_read_own on public.profiles
    for select to authenticated using (id = (select auth.uid()));

create policy projects_manage_own on public.projects
    for all to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()));

create policy molecules_read_own on public.molecules
    for select to authenticated using (user_id = (select auth.uid()));

create policy molecules_insert_own on public.molecules
    for insert to authenticated
    with check (
        user_id = (select auth.uid()) and exists (
            select 1 from public.projects
            where projects.id = molecules.project_id and projects.user_id = molecules.user_id
        )
    );

create policy simulations_read_own on public.simulations
    for select to authenticated using (user_id = (select auth.uid()));

create policy prediction_results_read_own on public.prediction_results
    for select to authenticated using (user_id = (select auth.uid()));

create policy prediction_results_insert_own on public.prediction_results
    for insert to authenticated with check (user_id = (select auth.uid()));

create or replace function public.save_completed_simulation(
    p_simulation_id uuid,
    p_molecule_id uuid,
    p_config jsonb,
    p_result jsonb,
    p_confidence double precision,
    p_started_at timestamptz
)
returns table (simulation_id uuid, compute_cost integer, credits_remaining integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
    caller_id uuid := auth.uid();
    current_credits integer;
    run_cost integer;
    property_count integer;
    valid_property_count integer;
    molecule_project_id uuid;
begin
    if caller_id is null then
        raise exception 'Sign in to save a simulation' using errcode = '42501';
    end if;

    -- Serialize submissions for the same account, including repeated run IDs.
    select profiles.credits into current_credits
    from public.profiles where profiles.id = caller_id for update;
    if not found then
        raise exception 'User profile is missing';
    end if;

    select simulations.compute_cost into run_cost from public.simulations
    where simulations.id = p_simulation_id and simulations.user_id = caller_id;
    if found then
        return query select p_simulation_id, run_cost, current_credits;
        return;
    end if;

    if p_simulation_id is null
        or jsonb_typeof(p_config -> 'properties') is distinct from 'array'
        or jsonb_typeof(p_result) is distinct from 'object' then
        raise exception 'Invalid simulation data' using errcode = '22023';
    end if;

    select count(*), count(distinct property) filter (
        where property in ('logp', 'pka', 'solubility', 'tpsa', 'bioavailability', 'toxicity')
    )
    into property_count, valid_property_count
    from jsonb_array_elements_text(p_config -> 'properties') as selected(property);

    if property_count = 0 or property_count <> valid_property_count then
        raise exception 'Select one or more valid simulation properties' using errcode = '22023';
    end if;
    run_cost := property_count * 2;

    select molecule.project_id into molecule_project_id
    from public.molecules as molecule
    join public.projects as project on project.id = molecule.project_id
    where molecule.id = p_molecule_id and molecule.user_id = caller_id
      and project.user_id = caller_id;
    if not found then
        raise exception 'Molecule not found' using errcode = '42501';
    end if;

    if current_credits is null or current_credits < run_cost then
        raise exception 'Insufficient credits';
    end if;

    insert into public.simulations (
        id, user_id, molecule_id, project_id, status, config_json, result_json,
        compute_cost, confidence_score, started_at, completed_at
    ) values (
        p_simulation_id, caller_id, p_molecule_id, molecule_project_id, 'completed',
        p_config, p_result, run_cost, p_confidence, p_started_at, now()
    );

    update public.profiles
    set credits = credits - run_cost
    where id = caller_id
    returning credits into current_credits;

    return query select p_simulation_id, run_cost, current_credits;
end;
$$;

revoke execute on function public.save_completed_simulation(uuid, uuid, jsonb, jsonb, double precision, timestamptz)
    from public, anon, authenticated;
grant execute on function public.save_completed_simulation(uuid, uuid, jsonb, jsonb, double precision, timestamptz)
    to authenticated;

notify pgrst, 'reload schema';
commit;
