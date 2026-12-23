# Balcão de pedidos

Cardápio digital e painel de pedidos para lanchonete. Funciona no celular.

- **Link do cliente:** https://lloja2627-alt.github.io/balcao/#cliente
  O cliente monta a sacola e envia. O pedido cai sozinho no painel e o cliente acompanha a etapa.
- **Painel da loja:** https://lloja2627-alt.github.io/balcao/
  Entre com o e-mail e a senha do dono (em Pedidos → Entrar). Pedidos novos aparecem na hora.

## Como funciona

- `index.html`: o aplicativo inteiro, num arquivo só (publicado pelo GitHub Pages).
- Banco de dados: Supabase, projeto `balcao`. Estrutura e regras de segurança em `supabase/schema.sql`.
- A chave que aparece no `index.html` é a chave pública (anon) do Supabase. Ela foi feita para ficar na página: quem não está logado só consegue ler o cardápio e criar pedido. Nunca coloque aqui a chave `service_role`.
- Este repositório é público: nunca suba senha, planilha preenchida ou dados de clientes.
- Quando o dono muda o cardápio (preço, foto, produto, loja aberta/fechada), o link do cliente se atualiza sozinho, sem mudar o endereço.
- Produto esgotado (`on:false`) pode ter `volta`, a data e hora em que ele volta a vender. Quem confere a hora é cada tela, em `vende()`; o painel não precisa estar aberto. Para saber se um produto está à venda, use `vende(p)`, nunca `p.on`.
- Ao aceitar, a loja escolhe a previsão; ao cancelar, o motivo. O cliente lê os dois pela função `andamento_pedido` (migração `20261223200000_previsao_e_motivo.sql`). Sem essa migração o site funciona, mas o cliente só vê a etapa.
- Pedido agendado: `loja.ag={on,dias,min}`, em Minha loja > Horário de funcionamento. Só vale com o horário automático ligado. No pedido, `ag` é a hora marcada, `t` passa a ser essa hora (conta no dia da entrega) e `cr` guarda quando ele chegou. Aceito antes da hora, fica em Agendados (`agEspera`) e passa sozinho para Em preparo. O banco confere com `agenda_ok` (migração `20261223230000_pedido_agendado`, aplicar antes do site).
- Cupom: `ate` (AAAA-MM-DD, o dia todo), `dias` (0 = domingo) e `max` (total de usos) são opcionais. Vale o dia da entrega. A página avisa com `cupFora` e `cupAcabou`, e o banco confere com `confere_regras_cupom` (migração `20261224000000_cupom_com_regras`, aplicar antes do site).
- Produto por dia e hora: `p.hr={dias,h}` diz quando vende e `p.promo={v,dias,h,ate}` é o preço que entra e sai sozinho. Vale a hora em que o cliente faz o pedido. Use sempre `vende(p)` e `precoDe(p)`, nunca `p.on` nem `p.preco`, para mostrar ou cobrar.
- Avaliação: a mensagem de "entregue" leva o link `#avaliar=<código do pedido>`. A nota entra pela função `avaliar_pedido` na tabela `avaliacoes` (migração `20261224010000_avaliacoes`, aplicar antes do site) e aparece em Relatórios e no cartão do pedido. Pedido anotado no Balcão não tem código, então a nota chega só pela conversa.
- Pedidos, gastos, cardápio e dados da loja ficam salvos na tabela `painel`. Quem entra com o mesmo login em outro aparelho vê tudo igual, e cada mudança aparece nos outros sozinha. Sem internet, a mudança fica no aparelho e é enviada quando a conexão volta.

## Primeiro acesso do dono

1. No Supabase: Authentication → Users → Add user → e-mail e senha (marque "Auto Confirm User").
2. Abra o painel, toque em **Entrar** e use esse e-mail e senha.
3. No primeiro login a loja é criada online com o cardápio que está no aparelho.

## Atendentes

O dono cria os logins em **Atendentes**, no painel, e escolhe o que cada pessoa pode ver e fazer. O link delas é https://lloja2627-alt.github.io/balcao/#equipe

- Quem barra o acesso é o banco (tabela `atendentes` e as regras em `supabase/migrations/20261222210000_atendentes.sql`). O painel só esconde o que a pessoa não pode usar.
- Criar login, trocar senha e excluir passam pela função `supabase/functions/atendentes`, que só aceita o dono.
- Só Balcão ou Mesas: vê os pedidos que a própria pessoa lançou e os das mesas. Os outros clientes e os cupons ficam com quem tem Pedidos.
- O banco aceita no máximo 15 pedidos do link por minuto (`privado.limite_de_pedidos`).
- O que vem do banco passa por `formLinha` antes de entrar no painel. Campo novo com número ou texto deve entrar lá também.
- Configuração nova no painel (`ADM.x`, linha `c:x`) nasce fechada para atendente. Para liberar, inclua em `privado.atendente_le`.
- Para publicar em outro projeto: primeiro a migração, depois a função, por último o site.

## Privacidade, termos e dados da empresa

- Os textos ficam em `LEGTXT`, no `index.html`, e abrem em `#privacidade`, `#termos` e `#trocas`. Se o site passar a guardar ou enviar outro dado, mude o texto e a data (`LEG_DATA`) junto.
- Nome, CNPJ ou CPF, endereço e e-mail são preenchidos pelo dono em **Minha loja → Dados legais** e aparecem no fim do cardápio.
- O cardápio não usa cookies nem ferramentas de rastreamento. Se um dia usar, é preciso pedir consentimento antes.
- As fontes Inter e Archivo ficam em `fonts/` (licença SIL OFL 1.1), sem depender do Google.

Ilustrações: Fluent Emoji 3D, © Microsoft, licença MIT. Foto do hambúrguer: Renee Comet, National Cancer Institute (domínio público).
