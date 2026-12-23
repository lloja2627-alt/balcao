-- Pedido agendado: o cliente marca a hora de receber (dados.ag, em milissegundos) e pode pedir com a loja fechada.
-- dados.loja.ag = {"on":true,"dias":0 a 6,"min":tempo de preparo em minutos}. Só vale com o horário automático ligado.
-- Aplicar antes do site. A mesma conta está em agHoras(), no index.html.
create function public.agenda_ok(d jsonb, ag jsonb, agora timestamptz default now()) returns boolean
language plpgsql stable set search_path = '' as $$
declare a jsonb := d->'loja'->'ag'; q timestamptz;
begin
  if a->'on' is distinct from 'true'::jsonb or d->'loja'->'hor'->'on' is distinct from 'true'::jsonb
    or jsonb_typeof(ag) is distinct from 'number' then return false; end if;
  q := to_timestamp((ag #>> '{}')::numeric / 1000);
  -- 15 minutos de folga para quem demorou a preencher ou está com o relógio adiantado
  return coalesce(q >= agora + make_interval(mins => (a->>'min')::int - 15)
    and (q at time zone 'America/Sao_Paulo')::date - (agora at time zone 'America/Sao_Paulo')::date <= least((a->>'dias')::int, 6)
    and public.loja_aberta(d, q), false);
exception when others then
  return false;
end $$;
revoke all on function public.agenda_ok(jsonb, jsonb, timestamptz) from public;
grant execute on function public.agenda_ok(jsonb, jsonb, timestamptz) to anon, authenticated;

-- Sem hora marcada, continua como antes: só com a loja aberta.
alter policy "cliente envia pedido" on public.pedidos
  with check (status = 'novo' and exists (select 1 from public.lojas l where l.id = loja_id
    and case when pedidos.dados->'ag' is null then public.loja_aberta(l.dados) else public.agenda_ok(l.dados, pedidos.dados->'ag') end));
