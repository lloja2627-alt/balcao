-- Reforço de segurança: cada papel fica só com a permissão que o site usa.

-- 1) Visitante (anon): lê o cardápio (sem a coluna "dono") e cria pedido. Nada mais.
revoke all on public.lojas, public.pedidos from public, anon, authenticated;
grant select (id, slug, dados, atualizado) on public.lojas to anon;
grant insert (id, loja_id, dados) on public.pedidos to anon;

-- 2) Dono logado: as regras de RLS continuam limitando à própria loja.
grant select on public.lojas to authenticated;
grant insert (slug, dados) on public.lojas to authenticated;
grant update (dados, atualizado) on public.lojas to authenticated;
grant select, delete on public.pedidos to authenticated;
grant insert (id, loja_id, dados) on public.pedidos to authenticated;
grant update (status) on public.pedidos to authenticated;

-- 3) Só o primeiro login cria a loja. Outra conta não consegue abrir loja neste banco.
create or replace function privado.ja_tem_loja() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.lojas);
$$;
revoke all on function privado.ja_tem_loja() from public, anon;
grant execute on function privado.ja_tem_loja() to authenticated;
drop policy if exists "dono cria loja" on public.lojas;
create policy "dono cria loja" on public.lojas for insert to authenticated
  with check (dono = (select auth.uid()) and not (select privado.ja_tem_loja()));

-- 4) O banco recusa pedido com formato inválido (um pedido quebrado travava o painel).
alter table public.pedidos add constraint pedidos_formato check (
  jsonb_typeof(dados) = 'object'
  and coalesce(jsonb_typeof(dados->'itens') = 'array', false)
  and case when jsonb_typeof(dados->'itens') = 'array'
        then jsonb_array_length(dados->'itens') between 1 and 60 else false end
  and not jsonb_path_exists(dados, 'strict $.itens[*] ? (@.type() != "object")')
);

-- 5) Função interna do Supabase que não precisa ser chamada pela internet.
do $$ begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
  end if;
end $$;

-- 6) Tabelas e funções novas nascem fechadas para visitante e usuário logado.
alter default privileges for role postgres in schema public revoke all on tables from anon, authenticated;
alter default privileges for role postgres in schema public revoke execute on functions from anon, authenticated;
