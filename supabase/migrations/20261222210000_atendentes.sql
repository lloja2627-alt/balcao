-- Atendentes: o dono cria um login para cada um e escolhe o que ele pode ver e fazer.
-- As regras do dono não mudam. Aqui entram só regras novas, para quem está na tabela "atendentes".
-- Criar, trocar senha e excluir login passa pela função supabase/functions/atendentes.

create table public.atendentes (
  id uuid primary key references auth.users(id) on delete cascade,
  loja_id uuid not null references public.lojas(id) on delete cascade,
  nome text not null check (length(btrim(nome)) between 1 and 60),
  email text not null,
  paginas text[] not null default '{}' check (paginas <@ array['pedidos','pedidos_excluir','balcao','mesas','editar','relatorios','gastos','gastos_lancar']),
  ativo boolean not null default true,
  criado timestamptz not null default now()
);
create index atendentes_loja_idx on public.atendentes(loja_id);
alter table public.atendentes enable row level security;
revoke all on public.atendentes from public, anon, authenticated;
grant select on public.atendentes to authenticated;
grant update (nome, paginas, ativo) on public.atendentes to authenticated;
grant all on public.atendentes to service_role;
create policy "dono ve atendentes" on public.atendentes for select to authenticated using (privado.e_dono_da_loja(loja_id));
create policy "atendente ve o proprio acesso" on public.atendentes for select to authenticated using (id = (select auth.uid()));
create policy "dono altera atendentes" on public.atendentes for update to authenticated
  using (privado.e_dono_da_loja(loja_id)) with check (privado.e_dono_da_loja(loja_id));

-- Loja e permissões de quem está logado. Vazio para o dono, para acesso pausado e para quem não é atendente.
create function privado.loja_do_atendente() returns uuid
language sql stable security definer set search_path = '' as $$
  select loja_id from public.atendentes where id = auth.uid() and ativo;
$$;
create function privado.paginas_do_atendente() returns text[]
language sql stable security definer set search_path = '' as $$
  select coalesce((select paginas from public.atendentes where id = auth.uid() and ativo), '{}'::text[]);
$$;

-- O que cada permissão deixa ler e gravar na tabela "painel".
-- Configuração nova (c:...) nasce fechada para atendente: para liberar, inclua o nome aqui.
create function privado.atendente_le(chave text, autor uuid, eu uuid, pg text[]) returns boolean
language sql immutable set search_path = '' as $$
  select case left(chave, 2)
    when 'p:' then true
    when 'c:' then chave in ('c:loja','c:ordem','c:catOrd','c:adics','c:bairros','c:cupons','c:cadastro','c:mesas','c:adBase4','c:bebBase','c:ativPlus')
      or (chave in ('c:socios','c:gcats') and pg && array['gastos','gastos_lancar','relatorios'])
    when 'o:' then pg && array['pedidos','balcao','mesas','relatorios']
    when 'g:' then pg && array['gastos','relatorios'] or ('gastos_lancar' = any(pg) and coalesce(autor = eu, false))
    else false end;
$$;
create function privado.atendente_grava(chave text, autor uuid, eu uuid, pg text[]) returns boolean
language sql immutable set search_path = '' as $$
  select case left(chave, 2)
    when 'p:' then 'editar' = any(pg)
    when 'c:' then (chave in ('c:ordem','c:catOrd','c:adics') and 'editar' = any(pg))
      or (chave = 'c:mesas' and pg && array['mesas','balcao'])
    when 'o:' then pg && array['pedidos','balcao','mesas']
    when 'g:' then 'gastos_lancar' = any(pg) and coalesce(autor = eu, false)
    else false end;
$$;
revoke all on function privado.loja_do_atendente(), privado.paginas_do_atendente(),
  privado.atendente_le(text, uuid, uuid, text[]), privado.atendente_grava(text, uuid, uuid, text[]) from public, anon;
grant execute on function privado.loja_do_atendente(), privado.paginas_do_atendente(),
  privado.atendente_le(text, uuid, uuid, text[]), privado.atendente_grava(text, uuid, uuid, text[]) to authenticated;

-- Quem criou cada linha. O site não consegue escolher esse valor: ele não tem permissão de gravar a coluna.
alter table public.painel add column autor uuid;
alter table public.painel alter column autor set default auth.uid();

create policy "atendente ve painel" on public.painel for select to authenticated
  using (loja_id = (select privado.loja_do_atendente())
    and privado.atendente_le(chave, autor, (select auth.uid()), (select privado.paginas_do_atendente())));
create policy "atendente grava painel" on public.painel for insert to authenticated
  with check (loja_id = (select privado.loja_do_atendente())
    and privado.atendente_grava(chave, autor, (select auth.uid()), (select privado.paginas_do_atendente())));
create policy "atendente altera painel" on public.painel for update to authenticated
  using (loja_id = (select privado.loja_do_atendente())
    and privado.atendente_grava(chave, autor, (select auth.uid()), (select privado.paginas_do_atendente())))
  with check (loja_id = (select privado.loja_do_atendente())
    and privado.atendente_grava(chave, autor, (select auth.uid()), (select privado.paginas_do_atendente())));

-- Atendente só apaga pedido se tiver a permissão. Sem ela, apaga só o que ele mesmo lançou
-- e a comanda da cozinha que some quando a mesa é fechada. Também não troca uma linha por outra.
create function privado.painel_atendente() returns trigger
language plpgsql set search_path = '' as $$
declare pg text[];
begin
  if privado.loja_do_atendente() is null then return new; end if;
  pg := privado.paginas_do_atendente();
  if new.chave <> old.chave or new.loja_id <> old.loja_id then
    raise exception 'Sem permissão para trocar o registro' using errcode = '42501';
  end if;
  if new.apagado and not old.apagado and left(old.chave, 2) = 'o:'
    and not 'pedidos_excluir' = any(pg)
    and old.autor is distinct from auth.uid()
    and not (pg && array['mesas'] and old.dados->>'naoConta' is not null) then
    raise exception 'Sem permissão para excluir pedido' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function privado.painel_atendente() from public, anon, authenticated;
create trigger painel_atendente before update on public.painel
  for each row when (auth.uid() is not null) execute function privado.painel_atendente();

-- Pedidos que chegam pelo link do cliente.
create policy "atendente ve pedidos" on public.pedidos for select to authenticated
  using (loja_id = (select privado.loja_do_atendente()) and 'pedidos' = any((select privado.paginas_do_atendente())::text[]));
create policy "atendente muda pedidos" on public.pedidos for update to authenticated
  using (loja_id = (select privado.loja_do_atendente()) and 'pedidos' = any((select privado.paginas_do_atendente())::text[]))
  with check (loja_id = (select privado.loja_do_atendente()) and 'pedidos' = any((select privado.paginas_do_atendente())::text[]));
create policy "atendente apaga pedidos" on public.pedidos for delete to authenticated
  using (loja_id = (select privado.loja_do_atendente()) and (select privado.paginas_do_atendente()) @> array['pedidos','pedidos_excluir']);

-- Atendente que edita o cardápio atualiza o link do cliente, mas só os produtos, as categorias e os adicionais.
-- WhatsApp da loja, taxas e cupons continuam só com o dono.
create function public.publica_cardapio(p_prods jsonb, p_cat_ord jsonb, p_adics jsonb) returns boolean
language plpgsql security definer set search_path = '' as $$
declare l uuid := privado.loja_do_atendente();
begin
  if l is null or not 'editar' = any(privado.paginas_do_atendente()) then
    raise exception 'Sem permissão para mudar o cardápio' using errcode = '42501';
  end if;
  if jsonb_typeof(p_prods) is distinct from 'array' or jsonb_typeof(p_cat_ord) is distinct from 'array' or jsonb_typeof(p_adics) is distinct from 'array' then
    raise exception 'Cardápio em formato inválido' using errcode = '22023';
  end if;
  update public.lojas set atualizado = now(),
    dados = dados || jsonb_build_object('prods', p_prods, 'catOrd', p_cat_ord, 'adics', p_adics, 'em', floor(extract(epoch from now()) * 1000))
  where id = l;
  return true;
end $$;
revoke all on function public.publica_cardapio(jsonb, jsonb, jsonb) from public, anon;
grant execute on function public.publica_cardapio(jsonb, jsonb, jsonb) to authenticated;
