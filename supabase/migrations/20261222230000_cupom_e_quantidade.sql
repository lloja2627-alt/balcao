-- 1) O link do cliente confere um código por vez. A lista de cupons deixa de ser pública.
create function public.cupom_da_loja(p_loja uuid, p_cod text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select c from public.painel p,
    jsonb_array_elements(case when jsonb_typeof(p.dados) = 'array' then p.dados else '[]'::jsonb end) c
  where p.loja_id = p_loja and p.chave = 'c:cupons' and not p.apagado
    and c->>'cod' = upper(btrim(p_cod))
  limit 1;
$$;
revoke all on function public.cupom_da_loja(uuid, text) from public;
grant execute on function public.cupom_da_loja(uuid, text) to anon, authenticated;
update public.lojas set dados = dados - 'cupons' where dados ? 'cupons';

-- 2) O banco recusa quantidade zero, negativa ou absurda, e valor negativo.
alter table public.pedidos add constraint pedidos_valores check (
  not jsonb_path_exists(dados, '$.itens[*] ? (@.q < 1 || @.q > 99 || @.preco < 0)')
  and not jsonb_path_exists(dados, '$ ? (@.taxa < 0 || @.desc < 0)')
);
