// Cria, troca a senha e exclui o login dos atendentes. Só o dono da loja consegue usar.
// As permissões (nome, páginas, pausado) o painel muda direto na tabela "atendentes".
import { createClient } from 'npm:@supabase/supabase-js@2.45.4';

const SITE = 'https://lloja2627-alt.github.io';
const PAGINAS = ['pedidos', 'pedidos_excluir', 'balcao', 'mesas', 'editar', 'relatorios', 'gastos', 'gastos_lancar'];
const cors = {
  'Access-Control-Allow-Origin': SITE,
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Vary': 'Origin',
};
const resp = (status: number, corpo: unknown) =>
  new Response(JSON.stringify(corpo), { status, headers: { ...cors, 'Content-Type': 'application/json' } });
const erro = (status: number, codigo: string) => resp(status, { erro: codigo });

const chaveSecreta = () => {
  try {
    const k = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}').default;
    if (k) return k as string;
  } catch { /* usa a chave antiga */ }
  return Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
};
const senhaOk = (s: unknown): s is string => typeof s === 'string' && s.length >= 8 && s.length <= 72;

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return erro(405, 'metodo');
  const adm = createClient(Deno.env.get('SUPABASE_URL')!, chaveSecreta(), { auth: { persistSession: false, autoRefreshToken: false } });

  const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  const { data: { user } } = await adm.auth.getUser(token);
  if (!user) return erro(401, 'login');
  const { data: loja, error: lojaErro } = await adm.from('lojas').select('id').eq('dono', user.id).maybeSingle();
  if (lojaErro) return erro(500, 'banco');
  if (!loja) return erro(403, 'so_dono');

  let c: Record<string, unknown>;
  try { c = await req.json(); } catch { return erro(400, 'formato'); }

  if (c.acao === 'criar') {
    const nome = String(c.nome ?? '').trim().slice(0, 60);
    const email = String(c.email ?? '').trim().toLowerCase();
    const paginas = Array.isArray(c.paginas) ? [...new Set(c.paginas)].filter((p) => PAGINAS.includes(p as string)) : [];
    if (!nome) return erro(400, 'nome');
    if (!/^\S+@\S+\.\S+$/.test(email)) return erro(400, 'email');
    if (!senhaOk(c.senha)) return erro(400, 'senha');
    if (!paginas.length) return erro(400, 'paginas');
    const { data, error } = await adm.auth.admin.createUser({ email, password: c.senha, email_confirm: true });
    if (error || !data.user) {
      if (error?.code === 'email_exists' || /already.*registered/i.test(error?.message ?? '')) return erro(409, 'email_existe');
      if (error?.code === 'weak_password') return erro(400, 'senha_fraca');
      return erro(500, 'criar');
    }
    const { data: at, error: e2 } = await adm.from('atendentes')
      .insert({ id: data.user.id, loja_id: loja.id, nome, email, paginas }).select().single();
    if (e2) { // sem a linha de permissões o login não serve para nada: desfaz
      await adm.auth.admin.deleteUser(data.user.id);
      return erro(500, 'criar');
    }
    return resp(200, { atendente: at });
  }

  if (c.acao === 'senha' || c.acao === 'excluir') {
    // só mexe em login que é atendente desta loja: nunca no do dono
    const { data: at } = await adm.from('atendentes').select('id').eq('id', String(c.id ?? '')).eq('loja_id', loja.id).maybeSingle();
    if (!at) return erro(404, 'nao_achou');
    if (c.acao === 'senha') {
      if (!senhaOk(c.senha)) return erro(400, 'senha');
      const { error } = await adm.auth.admin.updateUserById(at.id, { password: c.senha });
      if (error) return erro(error.code === 'weak_password' ? 400 : 500, error.code === 'weak_password' ? 'senha_fraca' : 'trocar');
      return resp(200, { ok: true });
    }
    const { error } = await adm.auth.admin.deleteUser(at.id);
    return error ? erro(500, 'excluir') : resp(200, { ok: true });
  }
  return erro(400, 'acao');
});
