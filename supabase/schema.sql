-- Banco do Balcão de pedidos (Supabase). Já aplicado no projeto "balcao".
-- Guardado aqui como registro, caso precise recriar em outro projeto.
-- Depois deste arquivo, rode também os de supabase/migrations/, em ordem (reforço de segurança).

create table public.lojas (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]{2,40}$'),
  dono uuid not null default auth.uid() references auth.users(id) on delete cascade,
  dados jsonb not null default '{}'::jsonb,          -- cardápio, bairros, cupons e dados da loja
  atualizado timestamptz not null default now()
);
create index lojas_dono_idx on public.lojas(dono);
alter table public.lojas enable row level security;
create policy "cardapio publico" on public.lojas for select to anon, authenticated using (true);
create policy "dono cria loja" on public.lojas for insert to authenticated with check (dono = (select auth.uid()));
create policy "dono altera loja" on public.lojas for update to authenticated using (dono = (select auth.uid())) with check (dono = (select auth.uid()));

create table public.pedidos (
  id uuid primary key default gen_random_uuid(),
  loja_id uuid not null references public.lojas(id) on delete cascade,
  criado timestamptz not null default now(),
  status text not null default 'novo' check (status in ('novo','preparo','saiu','pronto','concluido','cancelado')),
  dados jsonb not null check (pg_column_size(dados) < 30000)
);
create index pedidos_loja_criado_idx on public.pedidos(loja_id, criado desc);
alter table public.pedidos enable row level security;

create schema if not exists privado;
revoke all on schema privado from public, anon;
grant usage on schema privado to authenticated;
create or replace function privado.e_dono_da_loja(l uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from public.lojas where id = l and dono = auth.uid());
$$;
revoke all on function privado.e_dono_da_loja(uuid) from public, anon;
grant execute on function privado.e_dono_da_loja(uuid) to authenticated;

-- Cliente sem login só consegue CRIAR pedido, e só com a loja aberta.
create policy "cliente envia pedido" on public.pedidos for insert to anon, authenticated
  with check (status = 'novo' and exists (select 1 from public.lojas l where l.id = loja_id and coalesce((l.dados->'loja'->>'aberto')::boolean, true)));
create policy "dono ve pedidos" on public.pedidos for select to authenticated using (privado.e_dono_da_loja(loja_id));
create policy "dono muda pedidos" on public.pedidos for update to authenticated using (privado.e_dono_da_loja(loja_id)) with check (privado.e_dono_da_loja(loja_id));
create policy "dono apaga pedidos" on public.pedidos for delete to authenticated using (privado.e_dono_da_loja(loja_id));

-- O cliente acompanha a etapa do próprio pedido pelo código (uuid) que só ele tem.
create or replace function public.status_pedido(p uuid) returns text
language sql stable security definer set search_path = public as $$
  select status from public.pedidos where id = p;
$$;
revoke all on function public.status_pedido(uuid) from public;
grant execute on function public.status_pedido(uuid) to anon, authenticated;

grant select on public.lojas to anon, authenticated;
grant insert, update on public.lojas to authenticated;
grant insert on public.pedidos to anon, authenticated;
grant select, update, delete on public.pedidos to authenticated;

alter publication supabase_realtime add table public.pedidos;
