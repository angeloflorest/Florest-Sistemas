// =====================================================================
// MARIA — ASSISTENTE INTELIGENTE (núcleo do ERP)
// ---------------------------------------------------------------------
// Chat que chama a Edge Function EXISTENTE 'maria-chat' com o usuário já autenticado
// (supabase.functions.invoke envia o JWT da sessão). Body: { mensagem } — NUNCA empresa_id: a empresa é
// resolvida pelo backend. Nenhuma chave de IA / service_role fica no navegador. Resposta em `resposta`.
// A permissão maria_acessar controla menu, atalhos, navegação e envio. A Edge Function
// valida novamente o perfil autenticado antes de consultar dados ou executar ferramentas.
// =====================================================================
const MARIA_MSG_INICIAL = 'Olá! Sou a MARIA. O que você quer saber hoje?';
const MARIA_MSG_ESPERA = 'MARIA está analisando...';
const MARIA_TIMEOUT_MS = 90000;   // o botão nunca fica travado para sempre se a função não responder

// Imagem definitiva do atalho flutuante: basta informar o caminho/URL aqui.
// Se a imagem falhar ao carregar (arquivo ausente), o atalho mantém o placeholder simples (inicial "M").
const MARIA_AVATAR_URL = 'assets/maria-avatar.png';

// Sugestões rápidas. `preencher: true` apenas escreve o texto no campo (o usuário completa e envia),
// para perguntas que precisam de um complemento — os demais chips enviam a pergunta direto.
const MARIA_SUGESTOES = [
  { rotulo: 'Vendas de hoje' },
  { rotulo: 'Vendas de ontem' },
  { rotulo: 'Vendas do mês' },
  { rotulo: 'Formas de pagamento' },
  { rotulo: 'Produtos mais vendidos' },
  { rotulo: 'Estoque baixo' },
  { rotulo: 'Estoque zerado' },
  { rotulo: 'Buscar produto', preencher: true },
  { rotulo: 'Últimas vendas' },
];

// Telas onde o atalho flutuante NÃO aparece (valores = nome da view, igual a data-view/CARREGADORES_VIEW).
// Para esconder a MARIA flutuante em um módulo futuro, basta acrescentar o nome da view aqui.
const MARIA_FLUTUANTE_OCULTA_EM = ['maria', 'pdv', 'agenda', 'pets', 'pacotes', 'bar'];

let mariaEnviando = false;  // trava contra envio duplo
let mariaSeq = 0;           // muda a cada reinício; descarta respostas que chegam depois de logout/novo login

// "X" do atalho: esconde o atalho em TODO o ERP por 3 horas (só o atalho — a tela da MARIA continua no menu).
// O instante de volta fica em sessionStorage ('maria_oculta_ate', ms desde 1970): sobrevive a F5/troca de módulo,
// some ao fechar a aba. Se o navegador bloquear o sessionStorage, vale uma variável em memória.
// Um ÚNICO temporizador reexibe o atalho; ele só reavalia — nunca sobrepõe a regra de tela (MARIA_FLUTUANTE_OCULTA_EM).
const MARIA_OCULTA_CHAVE = 'maria_oculta_ate';
const MARIA_OCULTA_MS = 3 * 60 * 60 * 1000;
let mariaOcultaMem = 0;       // reserva, usada só se o sessionStorage não estiver disponível
let mariaOcultaUsaMem = false;
let mariaOcultaTimer = null;  // no máximo UM pendente

function mariaOcultaAte(){
  if(!mariaOcultaUsaMem){
    try { return Number(sessionStorage.getItem(MARIA_OCULTA_CHAVE)) || 0; }
    catch(e){ mariaOcultaUsaMem = true; }
  }
  return mariaOcultaMem;
}
function mariaOcultaGravar(ate){
  mariaOcultaMem = ate;
  if(mariaOcultaUsaMem) return;
  try {
    if(ate) sessionStorage.setItem(MARIA_OCULTA_CHAVE, String(ate)); else sessionStorage.removeItem(MARIA_OCULTA_CHAVE);
  } catch(e){ mariaOcultaUsaMem = true; }
}
function mariaOcultaAtiva(){
  const ate = mariaOcultaAte();
  if(!ate) return false;
  if(Date.now() >= ate){ mariaOcultaGravar(0); return false; }   // venceu: limpa a chave
  return true;
}
function mariaAgendarReaparecer(){
  if(mariaOcultaTimer){ clearTimeout(mariaOcultaTimer); mariaOcultaTimer = null; }
  const resta = mariaOcultaAte() - Date.now();
  if(!(resta > 0)) return;
  mariaOcultaTimer = setTimeout(() => { mariaOcultaTimer = null; atualizarMariaFlutuante(); }, resta + 50);
}
function atualizarMariaFlutuante(){
  const porTela = !mariaPodeAcessar() || !viewAtual || MARIA_FLUTUANTE_OCULTA_EM.includes(viewAtual);
  const porTempo = mariaOcultaAtiva();
  if(porTempo){ if(!mariaOcultaTimer) mariaAgendarReaparecer(); }
  else if(mariaOcultaTimer){ clearTimeout(mariaOcultaTimer); mariaOcultaTimer = null; }
  $('maria-flutuante').classList.toggle('hidden', porTela || porTempo);
}
function mariaOcultarPorTempo(){
  mariaOcultaGravar(Date.now() + MARIA_OCULTA_MS);
  mariaAgendarReaparecer();
  atualizarMariaFlutuante();
}
document.addEventListener('visibilitychange', () => { if(!document.hidden) atualizarMariaFlutuante(); });
mariaAgendarReaparecer();     // se a aba foi recarregada dentro das 3 horas, o temporizador volta a existir

function mariaAplicarAvatar(){
  const box = $('maria-fab-avatar');
  if(!MARIA_AVATAR_URL) return;
  const img = document.createElement('img');
  img.alt = '';
  img.addEventListener('load', () => { box.innerHTML = ''; box.appendChild(img); });
  img.addEventListener('error', () => { /* mantém o placeholder */ });
  img.src = MARIA_AVATAR_URL;
}

function mariaFormatar(texto){
  // Escapa tudo primeiro; só depois aplica **negrito** (nunca injeta HTML vindo da resposta).
  return escapeHtml(texto).replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>');
}

function mariaRolarFim(){
  const el = $('maria-mensagens');
  el.scrollTop = el.scrollHeight;
}

function mariaAdicionar(tipo, texto, comFormato){
  const div = document.createElement('div');
  div.className = 'maria-msg ' + tipo;
  if(comFormato) div.innerHTML = mariaFormatar(texto);
  else div.textContent = texto;
  $('maria-mensagens').appendChild(div);
  mariaRolarFim();
  return div;
}

function mariaTravar(travar){
  $('maria-texto').disabled = travar;
  $('maria-enviar').disabled = travar;
  document.querySelectorAll('#maria-sugestoes .maria-chip').forEach(b => { b.disabled = travar; });
}

// Volta o chat ao estado inicial (carga da página, login e logout): a conversa nunca passa para outro usuário.
function mariaReiniciar(){
  mariaSeq++;
  mariaEnviando = false;
  $('maria-mensagens').innerHTML = '';
  mariaAdicionar('maria', MARIA_MSG_INICIAL, false);
  $('maria-texto').value = '';
  $('maria-texto').style.height = '';
  mariaTravar(false);
}

function mariaMensagemErro(error){
  // Só mensagens FIXAS e conhecidas: nada do que o backend devolve (erro/error/message/corpo) é exibido.
  const status = error && error.context && typeof error.context.status === 'number' ? error.context.status : 0;
  if(status === 401) return 'Sua sessão expirou. Entre novamente no ERP para falar com a MARIA.';
  if(status === 403) return 'Seu usuário não tem acesso a esta consulta.';
  return 'A MARIA não conseguiu responder agora. Tente novamente em instantes.';
}

function mariaPodeAcessar(){
  return !!acesso.userId && acesso.ativo && podeAcessar('maria_acessar');
}
async function mariaEnviar(textoBruto){
  if(!mariaPodeAcessar()) return;
  if(mariaEnviando) return;                       // evita envio duplo
  const texto = String(textoBruto == null ? '' : textoBruto).trim();
  if(!texto) return;

  mariaEnviando = true;
  const seq = mariaSeq;
  mariaTravar(true);
  mariaAdicionar('usuario', texto, false);
  $('maria-texto').value = '';
  $('maria-texto').style.height = '';
  const espera = mariaAdicionar('maria espera', MARIA_MSG_ESPERA, false);

  let resposta = '';
  let erro = '';
  let timer = null;
  try{
    const chamada = supabase.functions.invoke('maria-chat', { body: { mensagem: texto } });
    const limite = new Promise((_, rej) => { timer = setTimeout(() => rej(new Error('timeout')), MARIA_TIMEOUT_MS); });
    const { data, error } = await Promise.race([chamada, limite]);
    if(error) erro = mariaMensagemErro(error);
    else if(data && typeof data.resposta === 'string' && data.resposta.trim()) resposta = data.resposta;
    else erro = 'A MARIA não retornou uma resposta. Tente reformular a pergunta.';
  } catch(e){
    erro = (e && e.message === 'timeout')
      ? 'A MARIA está demorando mais que o normal. Tente novamente em instantes.'
      : 'Não foi possível falar com a MARIA agora. Verifique sua conexão e tente novamente.';
  } finally {
    if(timer) clearTimeout(timer);
  }

  if(seq !== mariaSeq) return;                    // chat reiniciado (logout/login) enquanto aguardava
  espera.remove();
  if(resposta) mariaAdicionar('maria', resposta, true);
  else mariaAdicionar('maria erro', erro, false);
  mariaEnviando = false;
  mariaTravar(false);
  if(window.innerWidth > 760) $('maria-texto').focus();
}

function mariaAbrir(){
  if(!mariaPodeAcessar()) return;
  mariaRolarFim();
  if(window.innerWidth > 760 && !mariaEnviando) $('maria-texto').focus();
}

(function iniciarMaria(){
  const sug = $('maria-sugestoes');
  MARIA_SUGESTOES.forEach(s => {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'maria-chip';
    b.textContent = s.rotulo;
    b.addEventListener('click', () => {
      if(mariaEnviando) return;
      if(s.preencher){
        const campo = $('maria-texto');
        campo.value = s.rotulo + ': ';
        campo.focus();
        campo.dispatchEvent(new Event('input'));
      } else {
        mariaEnviar(s.rotulo);
      }
    });
    sug.appendChild(b);
  });

  const campo = $('maria-texto');
  $('maria-form').addEventListener('submit', (ev) => { ev.preventDefault(); mariaEnviar(campo.value); });
  campo.addEventListener('keydown', (ev) => {
    if(ev.key === 'Enter' && !ev.shiftKey && !ev.isComposing){ ev.preventDefault(); mariaEnviar(campo.value); }
  });
  campo.addEventListener('input', () => {              // cresce até ~4 linhas
    campo.style.height = 'auto';
    campo.style.height = Math.min(campo.scrollHeight, 120) + 'px';
  });
  $('maria-flutuante').addEventListener('click', (ev) => {
    if(ev.target.closest('#maria-fab-x')){ ev.stopPropagation(); mariaOcultarPorTempo(); return; }   // X: só esconde o atalho
    abrirView('maria');
  });
  mariaAplicarAvatar();
  mariaReiniciar();
})();
