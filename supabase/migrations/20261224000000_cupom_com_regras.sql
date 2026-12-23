-- Cupom com validade ("ate": "AAAA-MM-DD", o dia todo), dias da semana ("dias": [0 = domingo … 6]) e total de usos ("max").
-- As três regras são opcionais: cupom sem elas continua como antes. Vale o dia da entrega, na hora de Brasília.
-- Aplicar antes do site. Não depende de 20261223010000_correcoes_da_banca: pode entrar antes ou depois dela.
create function privado.cupom_cru(p_loja uuid, p_cod text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select c from public.painel p,
    jsonb_array_elements(case when jsonb_typeof(p.dados) = 'array' then p.dados else '[]'::jsonb end) c
  where p.loja_id = p_loja and p.chave = 'c:cupons' and not p.apagado
    and c->>'cod' = upper(btrim(p_cod))
  limit 1;
$$;

-- pedido cancelado ou apagado devolve o uso
create function privado.cupom_acabou(p_loja uuid, c jsonb) returns boolean
language sql stable security definer set search_path = '' as $$
  select case when jsonb_typeof(c->'max') = 'number' and (c->>'max')::numeric > 0 then
    (select count(*) from public.pedidos p where p.loja_id = p_loja and p.status <> 'cancelado'
       and upper(btrim(p.dados->>'cupom')) = c->>'cod') >= (c->>'max')::numeric
  else false end;
$$;

-- O cliente recebe as regras do código que digitou e se ele acabou, mas não o total de usos.
create or replace function public.cupom_da_loja(p_loja uuid, p_cod text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select (c - 'max') || case when privado.cupom_acabou(p_loja, c) then '{"acabou":true}'::jsonb else '{}'::jsonb end
  from privado.cupom_cru(p_loja, p_cod) c where c is not null;
$$;

-- Trigger separado do pedidos_cupom, que cuida do "uma vez por cliente".
create function privado.confere_regras_cupom() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  cod text := upper(btrim(coalesce(new.dados->>'cupom', '')));
  c jsonb; t timestamp;
begin
  if cod = '' then return new; end if;
  -- mesmo pedido enviado de novo porque a resposta se perdeu: a chave repetida é recusada logo depois
  if exists (select 1 from public.pedidos where id = new.id) then return new; end if;
  c := privado.cupom_cru(new.loja_id, cod);
  t := (case when jsonb_typeof(new.dados->'ag') = 'number' then to_timestamp((new.dados->>'ag')::numeric / 1000) else now() end) at time zone 'America/Sao_Paulo';
  if c->>'ate' ~ '^\d{4}-\d\d-\d\d$' and to_char(t, 'YYYY-MM-DD') > c->>'ate' then raise exception 'cupom_invalido'; end if;
  if jsonb_typeof(c->'dias') = 'array' and c->'dias' <> '[]'::jsonb
    and not c->'dias' @> to_jsonb(extract(dow from t)::int) then raise exception 'cupom_invalido'; end if;
  if c ? 'max' then
    -- dois pedidos disputando o último uso entram um de cada vez
    perform pg_advisory_xact_lock(hashtextextended('usos' || new.loja_id::text || cod, 0));
    if privado.cupom_acabou(new.loja_id, c) then raise exception 'cupom_invalido'; end if;
  end if;
  return new;
end $$;
revoke all on function privado.cupom_cru(uuid, text), privado.cupom_acabou(uuid, jsonb), privado.confere_regras_cupom() from public, anon, authenticated;
create trigger pedidos_cupom_regras before insert on public.pedidos
  for each row execute function privado.confere_regras_cupom();
