-- Correções da revisão de 22/12/2026: permissões do atendente, limite de pedidos falsos e cupom na reabertura.
-- Pode ser aplicada antes do site novo: o site antigo continua funcionando.

-- 1) Código de pedido, produto, gasto e adicional: só letras, números, _ e -.
--    Um código com aspas ou < > virava comando na tela de quem abrisse o painel ou o cardápio.
create function privado.codigo_ok(c text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(c ~ '^[A-Za-z0-9_-]{1,60}$', false);
$$;
revoke all on function privado.codigo_ok(text) from public, anon, authenticated;
grant execute on function privado.codigo_ok(text) to authenticated;

-- 2) O que o atendente lê.
--    Cupons: só quem cuida dos pedidos, porque o painel confere o desconto de cada um.
create or replace function privado.atendente_le(chave text, autor uuid, eu uuid, pg text[]) returns boolean
language sql immutable set search_path = '' as $$
  select case left(chave, 2)
    when 'p:' then true
    when 'c:' then chave in ('c:loja','c:ordem','c:catOrd','c:adics','c:bairros','c:cadastro','c:mesas','c:adBase4','c:bebBase','c:ativPlus')
      or (chave = 'c:cupons' and 'pedidos' = any(pg))
      or (chave in ('c:socios','c:gcats') and pg && array['gastos','gastos_lancar','relatorios'])
    when 'o:' then pg && array['pedidos','balcao','mesas','relatorios']
    when 'g:' then pg && array['gastos','relatorios'] or ('gastos_lancar' = any(pg) and coalesce(autor = eu, false))
    else false end;
$$;
--    Pedidos: quem só anota no Balcão ou atende Mesas vê os que ele mesmo lançou e os das mesas,
--    que não têm nome, telefone nem endereço (e a marca de pedido apagado, que é vazia). Os outros clientes ficam com quem tem Pedidos ou Relatórios.
create function privado.atendente_ve_pedido(chave text, autor uuid, dados jsonb, eu uuid, pg text[]) returns boolean
language sql immutable set search_path = '' as $$
  select left(chave, 2) <> 'o:' or dados is null or pg && array['pedidos','relatorios']
    or (pg && array['balcao','mesas'] and (coalesce(autor = eu, false) or coalesce(dados->>'tipo' = 'mesa', false)));
$$;
revoke all on function privado.atendente_ve_pedido(text, uuid, jsonb, uuid, text[]) from public, anon;
grant execute on function privado.atendente_ve_pedido(text, uuid, jsonb, uuid, text[]) to authenticated;

alter policy "atendente ve painel" on public.painel
  using (loja_id = (select privado.loja_do_atendente())
    and privado.atendente_le(chave, autor, (select auth.uid()), (select privado.paginas_do_atendente()))
    and privado.atendente_ve_pedido(chave, autor, dados, (select auth.uid()), (select privado.paginas_do_atendente())));
alter policy "atendente altera painel" on public.painel
  using (loja_id = (select privado.loja_do_atendente())
    and privado.atendente_grava(chave, autor, (select auth.uid()), (select privado.paginas_do_atendente()))
    and privado.atendente_ve_pedido(chave, autor, dados, (select auth.uid()), (select privado.paginas_do_atendente())));

-- Quem não vê todos os pedidos pergunta qual é o próximo número, para não repetir.
create function public.proximo_numero() returns integer
language plpgsql stable security definer set search_path = '' as $$
declare l uuid := privado.loja_do_atendente();
begin
  if l is null or not privado.paginas_do_atendente() && array['balcao','mesas','pedidos'] then
    raise exception 'Sem permissão' using errcode = '42501';
  end if;
  return (select coalesce(max(case when jsonb_typeof(dados->'n') = 'number' then least((dados->>'n')::numeric, 1000000000) end), 0)::integer + 1
          from public.painel where loja_id = l and left(chave, 2) = 'o:' and not apagado);
end $$;
revoke all on function public.proximo_numero() from public, anon;
grant execute on function public.proximo_numero() to authenticated;

-- 3) O que o atendente grava.
--    Sem a permissão de excluir, não dá para sumir com uma venda por outro caminho: marcar que ela não conta,
--    criar o registro já apagado, trocar os valores de um pedido concluído ou cancelar o que já foi entregue.
create or replace function privado.painel_atendente() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  pg text[];
  exclui boolean;
begin
  if privado.loja_do_atendente() is null then return new; end if;
  pg := privado.paginas_do_atendente();
  exclui := 'pedidos_excluir' = any(pg);

  if not privado.codigo_ok(substr(new.chave, 3)) then
    raise exception 'Código inválido' using errcode = '42501';
  end if;
  if not new.apagado and left(new.chave, 2) in ('o:', 'p:', 'g:') then
    if jsonb_typeof(new.dados) is distinct from 'object'
      or (new.dados ? 'id' and not privado.codigo_ok(new.dados->>'id'))
      or (left(new.chave, 2) = 'o:' and jsonb_typeof(new.dados->'itens') is distinct from 'array') then
      raise exception 'Registro em formato inválido' using errcode = '42501';
    end if;
  end if;

  if tg_op = 'INSERT' then
    -- gravação por cima de uma linha que já existe: quem confere é a regra de alteração, logo abaixo
    if left(new.chave, 2) = 'o:' and new.apagado and not exclui
      and not exists (select 1 from public.painel p where p.loja_id = new.loja_id and p.chave = new.chave) then
      raise exception 'Sem permissão para excluir pedido' using errcode = '42501';
    end if;
    return new;
  end if;

  if new.chave <> old.chave or new.loja_id <> old.loja_id then
    raise exception 'Sem permissão para trocar o registro' using errcode = '42501';
  end if;
  if left(old.chave, 2) = 'o:' and not old.apagado and not exclui then
    if new.apagado then
      -- o pedido do link (código longo) é do cliente, mesmo quando foi o aparelho do atendente que o trouxe
      if (old.autor is distinct from auth.uid() or length(old.chave) > 30)
        and not (pg && array['mesas'] and old.dados->>'naoConta' is not null) then
        raise exception 'Sem permissão para excluir pedido' using errcode = '42501';
      end if;
    else
      if (new.dados->'naoConta') is distinct from (old.dados->'naoConta') then
        raise exception 'Sem permissão para tirar o pedido das vendas' using errcode = '42501';
      end if;
      if old.dados->>'status' = 'concluido' then
        if (new.dados->'itens') is distinct from (old.dados->'itens')
          or (new.dados->'taxa') is distinct from (old.dados->'taxa')
          or (new.dados->'desc') is distinct from (old.dados->'desc')
          or (new.dados->'t') is distinct from (old.dados->'t') then
          raise exception 'Pedido concluído não muda de valor' using errcode = '42501';
        end if;
        -- sobra um tempo para desfazer um toque errado
        if new.dados->>'status' is distinct from 'concluido' and old.atualizado < now() - interval '15 minutes' then
          raise exception 'Pedido concluído não volta de etapa' using errcode = '42501';
        end if;
      end if;
    end if;
  end if;
  return new;
end $$;
revoke all on function privado.painel_atendente() from public, anon, authenticated;
drop trigger painel_atendente on public.painel;
create trigger painel_atendente before insert or update on public.painel
  for each row when (auth.uid() is not null) execute function privado.painel_atendente();

-- 4) O cardápio publicado por atendente só entra com códigos, preços e tamanho válidos.
create or replace function public.publica_cardapio(p_prods jsonb, p_cat_ord jsonb, p_adics jsonb) returns boolean
language plpgsql security definer set search_path = '' as $$
declare l uuid := privado.loja_do_atendente();
begin
  if l is null or not 'editar' = any(privado.paginas_do_atendente()) then
    raise exception 'Sem permissão para mudar o cardápio' using errcode = '42501';
  end if;
  if jsonb_typeof(p_prods) is distinct from 'array' or jsonb_typeof(p_cat_ord) is distinct from 'array' or jsonb_typeof(p_adics) is distinct from 'array' then
    raise exception 'Cardápio em formato inválido' using errcode = '22023';
  end if;
  if jsonb_array_length(p_prods) > 1000 or jsonb_array_length(p_cat_ord) > 200 or jsonb_array_length(p_adics) > 500
    or pg_column_size(p_prods) > 6000000
    or exists (select 1 from jsonb_array_elements(p_cat_ord) x where jsonb_typeof(x) <> 'string')
    or exists (select 1 from jsonb_array_elements(p_prods) x where jsonb_typeof(x) <> 'object'
      or not privado.codigo_ok(x->>'id') or jsonb_typeof(x->'nome') is distinct from 'string'
      or case when jsonb_typeof(x->'preco') = 'number' then (x->>'preco')::numeric not between 0 and 100000 else true end)
    or exists (select 1 from jsonb_array_elements(p_adics) x where jsonb_typeof(x) <> 'object'
      or not privado.codigo_ok(x->>'id')
      or case when jsonb_typeof(x->'v') = 'number' then (x->>'v')::numeric not between 0 and 100000 else true end) then
    raise exception 'Cardápio em formato inválido' using errcode = '22023';
  end if;
  update public.lojas set atualizado = now(),
    dados = dados || jsonb_build_object('prods', p_prods, 'catOrd', p_cat_ord, 'adics', p_adics, 'em', floor(extract(epoch from now()) * 1000))
  where id = l;
  return true;
end $$;

-- 5) Cupom: reabrir um pedido cancelado também confere se o cliente já usou o cupom em outro.
create or replace function privado.confere_cupom() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  cod text := upper(btrim(coalesce(new.dados->>'cupom', '')));
  tel text := privado.tel_chave(new.dados->>'tel');
begin
  if tg_op = 'INSERT' then
    -- mesmo pedido enviado de novo porque a resposta se perdeu: a chave repetida é recusada logo depois
    if exists (select 1 from public.pedidos where id = new.id) then return new; end if;
    if cod = '' then
      if jsonb_path_exists(new.dados, '$ ? (@.desc > 0)') then raise exception 'cupom_invalido'; end if;
      return new;
    end if;
    -- o código inteiro precisa ser um cupom da loja: dois códigos juntos não passam
    if public.cupom_da_loja(new.loja_id, cod) is null then raise exception 'cupom_invalido'; end if;
    if tel is null then raise exception 'cupom_sem_whatsapp'; end if;
  elsif cod = '' or tel is null then
    return new;
  end if;
  -- dois pedidos enviados ao mesmo tempo entram um de cada vez
  perform pg_advisory_xact_lock(hashtextextended(new.loja_id::text || cod || tel, 0));
  if exists (select 1 from public.pedidos p
             where p.loja_id = new.loja_id and p.id <> new.id and p.status <> 'cancelado'
               and upper(btrim(p.dados->>'cupom')) = cod
               and privado.tel_chave(p.dados->>'tel') = tel) then
    raise exception 'cupom_usado';
  end if;
  return new;
end $$;
revoke all on function privado.confere_cupom() from public, anon, authenticated;
create trigger pedidos_cupom_reabre before update of status on public.pedidos
  for each row when (old.status = 'cancelado' and new.status <> 'cancelado') execute function privado.confere_cupom();

-- 6) No máximo 15 pedidos por minuto em cada loja, para uma enxurrada de pedidos falsos não travar o painel.
create function privado.limite_de_pedidos() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.pedidos where id = new.id) then return new; end if;
  perform pg_advisory_xact_lock(hashtextextended('limite' || new.loja_id::text, 0));
  if (select count(*) from public.pedidos p
      where p.loja_id = new.loja_id and p.criado > clock_timestamp() - interval '1 minute') >= 15 then
    raise exception 'muitos_pedidos';
  end if;
  return new;
end $$;
revoke all on function privado.limite_de_pedidos() from public, anon, authenticated;
create trigger pedidos_limite before insert on public.pedidos
  for each row execute function privado.limite_de_pedidos();
