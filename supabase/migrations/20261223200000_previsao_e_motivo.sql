-- Previsão ao aceitar e motivo ao cancelar: a loja grava, e o cliente lê só no pedido dele.
-- Aplicar antes do site. O site também funciona sem ela: o cliente só não vê a previsão nem o motivo.
alter table public.pedidos
  add column previsao timestamptz,
  add column motivo text check (char_length(motivo) <= 120);
-- quem pode mudar cada pedido continua nas regras que já existem (dono e atendente com Pedidos)
grant update (previsao, motivo) on public.pedidos to authenticated;

-- Como status_pedido: só responde a quem tem o código do pedido.
create function public.andamento_pedido(p uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('st', status,
    'prev', case when status in ('preparo','saiu') then floor(extract(epoch from previsao) * 1000) end,
    'mot', case when status = 'cancelado' then motivo end)
  from public.pedidos where id = p;
$$;
revoke all on function public.andamento_pedido(uuid) from public;
grant execute on function public.andamento_pedido(uuid) to anon, authenticated;
