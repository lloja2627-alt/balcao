-- Dados do painel salvos no banco, para o mesmo login ver tudo igual em qualquer aparelho.
-- Cada linha é uma informação: o:<pedido>, g:<gasto>, p:<produto> ou c:<configuração>.

create table public.painel (
  loja_id uuid not null references public.lojas(id) on delete cascade,
  chave text not null check (length(chave) between 3 and 80),
  dados jsonb,                                       -- vazio quando a informação foi apagada
  apagado boolean not null default false,            -- marca para os outros aparelhos apagarem também
  atualizado timestamptz not null default now(),
  primary key (loja_id, chave),
  constraint painel_dados check (apagado = (dados is null)),
  constraint painel_tamanho check (dados is null or pg_column_size(dados) < 3000000)
);
create index painel_loja_atualizado_idx on public.painel(loja_id, atualizado);
alter table public.painel enable row level security;

-- Só o dono logado lê e grava, e só na própria loja. Visitante não tem nenhum acesso.
create policy "dono ve painel" on public.painel for select to authenticated using (privado.e_dono_da_loja(loja_id));
create policy "dono grava painel" on public.painel for insert to authenticated with check (privado.e_dono_da_loja(loja_id));
create policy "dono altera painel" on public.painel for update to authenticated using (privado.e_dono_da_loja(loja_id)) with check (privado.e_dono_da_loja(loja_id));

revoke all on public.painel from public, anon, authenticated;
grant select on public.painel to authenticated;
grant insert (loja_id, chave, dados, apagado) on public.painel to authenticated;
grant update (loja_id, chave, dados, apagado) on public.painel to authenticated;

-- A hora da mudança é sempre a do banco, nunca a do aparelho.
create or replace function privado.painel_hora() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.atualizado := clock_timestamp();
  return new;
end $$;
revoke all on function privado.painel_hora() from public, anon, authenticated;
create trigger painel_hora before insert or update on public.painel
  for each row execute function privado.painel_hora();

-- Avisa os outros aparelhos na hora.
alter publication supabase_realtime add table public.painel;
