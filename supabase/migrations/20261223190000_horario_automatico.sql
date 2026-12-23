-- Horário automático: a loja abre e fecha sozinha, e quem confere é o banco.
-- dados.loja.hor = {"on":true,"d":[7 dias, domingo primeiro; cada um null ou [abre, fecha] em minutos]}
--   fecha <= abre quer dizer que passa da meia-noite.
-- dados.loja.man = {"v":true|false,"ate":milissegundos}: o dono abriu ou fechou no botão; vale até a próxima troca do horário.
-- Sem "hor" ligado, continua valendo só o botão (dados.loja.aberto), como antes. A mesma conta está em aberta(), no index.html.
create or replace function public.loja_aberta(d jsonb, agora timestamptz default now()) returns boolean
language plpgsql stable set search_path = '' as $$
declare l jsonb := d->'loja'; h jsonb := l->'hor'; t timestamp; m int; dia int; x jsonb;
begin
  if h->'on' is distinct from 'true'::jsonb then return coalesce((l->>'aberto')::boolean, true); end if;
  if (l->'man'->>'ate')::numeric > extract(epoch from agora) * 1000 then return (l->'man'->>'v')::boolean; end if;
  t := agora at time zone 'America/Sao_Paulo';
  m := extract(hour from t)::int * 60 + extract(minute from t)::int;
  dia := extract(dow from t)::int;
  x := h->'d'->dia;
  if jsonb_typeof(x) = 'array' and m >= (x->>0)::int and ((x->>1)::int <= (x->>0)::int or m < (x->>1)::int) then return true; end if;
  x := h->'d'->((dia + 6) % 7); -- o de ontem que passou da meia-noite
  return coalesce(jsonb_typeof(x) = 'array' and (x->>1)::int <= (x->>0)::int and m < (x->>1)::int, false);
exception when others then
  return coalesce(l->'aberto' is distinct from 'false'::jsonb, true); -- horário com defeito não pode parar a loja
end $$;
revoke all on function public.loja_aberta(jsonb, timestamptz) from public;
grant execute on function public.loja_aberta(jsonb, timestamptz) to anon, authenticated;

alter policy "cliente envia pedido" on public.pedidos
  with check (status = 'novo' and exists (select 1 from public.lojas l where l.id = loja_id and public.loja_aberta(l.dados)));
