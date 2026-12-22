-- Cada cliente (WhatsApp) usa cada cupom uma vez só, e cada pedido leva um cupom só.
-- Pedido cancelado ou apagado devolve o cupom ao cliente.

-- DDD + 8 últimos números: com ou sem 55, zero na frente ou nono dígito é o mesmo cliente.
create function privado.tel_chave(t text) returns text
language sql immutable set search_path = '' as $$
  select case when length(n) in (10, 11) then left(n, 2) || right(n, 8) end
  from (select case when length(d) in (12, 13) and d like '55%' then substr(d, 3) else d end n
        from (select ltrim(regexp_replace(coalesce(t, ''), '\D', '', 'g'), '0') d) a) b;
$$;

create function privado.confere_cupom() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  cod text := upper(btrim(coalesce(new.dados->>'cupom', '')));
  tel text := privado.tel_chave(new.dados->>'tel');
begin
  if cod = '' then
    if jsonb_path_exists(new.dados, '$ ? (@.desc > 0)') then raise exception 'cupom_invalido'; end if;
    return new;
  end if;
  -- o código inteiro precisa ser um cupom da loja: dois códigos juntos não passam
  if public.cupom_da_loja(new.loja_id, cod) is null then raise exception 'cupom_invalido'; end if;
  if tel is null then raise exception 'cupom_sem_whatsapp'; end if;
  -- dois pedidos enviados ao mesmo tempo entram um de cada vez
  perform pg_advisory_xact_lock(hashtextextended(new.loja_id::text || cod || tel, 0));
  if exists (select 1 from public.pedidos p
             where p.loja_id = new.loja_id and p.status <> 'cancelado'
               and upper(btrim(p.dados->>'cupom')) = cod
               and privado.tel_chave(p.dados->>'tel') = tel) then
    raise exception 'cupom_usado';
  end if;
  return new;
end $$;
revoke all on function privado.tel_chave(text), privado.confere_cupom() from public, anon, authenticated;

create trigger pedidos_cupom before insert on public.pedidos
  for each row execute function privado.confere_cupom();
