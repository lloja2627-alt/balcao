-- Nota de 1 a 5 e comentário que o cliente deixa depois de receber o pedido.
-- Aplicar antes do site: a mensagem de "entregue" passa a levar o link da avaliação.
create table public.avaliacoes (
  pedido_id uuid primary key references public.pedidos(id) on delete cascade, -- excluir o pedido apaga a avaliação
  loja_id uuid not null references public.lojas(id) on delete cascade,
  nota smallint not null check (nota between 1 and 5),
  texto text check (char_length(texto) between 1 and 300),
  criado timestamptz not null default now()
);
create index avaliacoes_loja_criado_idx on public.avaliacoes(loja_id, criado desc);
alter table public.avaliacoes enable row level security;

-- Só a loja lê. Ninguém grava direto na tabela, nem o dono: a nota só entra pela função abaixo.
create policy "dono ve avaliacoes" on public.avaliacoes for select to authenticated
  using (privado.e_dono_da_loja(loja_id));
create policy "atendente ve avaliacoes" on public.avaliacoes for select to authenticated
  using (loja_id = (select privado.loja_do_atendente())
    and (select privado.paginas_do_atendente())::text[] && array['pedidos','relatorios']);
revoke all on public.avaliacoes from public, anon, authenticated;
grant select on public.avaliacoes to authenticated;

-- Só avalia quem tem o código do pedido, só depois de entregue e por até 30 dias.
-- Avaliar de novo troca a nota anterior: cada pedido tem no máximo uma.
create function public.avaliar_pedido(p uuid, p_nota int, p_texto text default null) returns boolean
language plpgsql security definer set search_path = '' as $$
declare l uuid;
begin
  if p_nota is null or p_nota not between 1 and 5 then
    raise exception 'nota_invalida' using errcode = '22023';
  end if;
  select loja_id into l from public.pedidos
    where id = p and status = 'concluido' and criado > now() - interval '30 days';
  if l is null then return false; end if;
  insert into public.avaliacoes (pedido_id, loja_id, nota, texto)
    values (p, l, p_nota, nullif(left(btrim(p_texto), 300), ''))
  on conflict (pedido_id) do update set nota = excluded.nota, texto = excluded.texto, criado = now();
  return true;
end $$;
revoke all on function public.avaliar_pedido(uuid, int, text) from public;
grant execute on function public.avaliar_pedido(uuid, int, text) to anon, authenticated;
