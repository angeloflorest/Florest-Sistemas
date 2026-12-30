// ---------- PDV ----------
// Fluxo por leitor de código de barras (o leitor "digita" o código e envia Enter):
//   bipou → localiza pelo GTIN/código no servidor → adiciona ao cupom → limpa o campo →
//   foco de volta no campo → pronto para o próximo. Bipar de novo o mesmo produto soma a quantidade.
// A busca manual (por nome/código) continua funcionando no mesmo campo.

let pdvProdutoAtivo = null;
let pdvResultadosAtuais = [];
let pdvIndiceAtivo = -1;
let pdvBuscaSeq = 0;
// Busca paginada do PDV (Migration 039): o banco devolve a lista em páginas e o PDV carrega a próxima ao rolar.
const PDV_PAGINA_BUSCA = 50;
let pdvRpcBuscar = null;          // null = ainda não sabe; true = RPC pdv_produtos_buscar ok; false = não existe (cai na consulta antiga)
let pdvBuscaTermo = '';           // termo da lista que está na tela
let pdvBuscaTotal = 0;            // total de produtos que casam com o termo (informado pelo banco)
let pdvBuscaOffset = 0;           // quantos registros já foram lidos do banco
let pdvBuscaTemMais = false;      // ainda há páginas a carregar
let pdvBuscaLimitada = false;     // banco sem a Migration 039: lista limitada (até 50)
let pdvBuscaErroMais = false;     // falha ao carregar a próxima página (rolar de novo tenta outra vez)
let pdvBuscaCarregandoRef = null; // lista (array) para a qual há uma página sendo carregada
let pdvBuscaPromessa = null;
let pdvRenderRef = null;          // array já desenhado na tela
let pdvRenderQtd = 0;             // quantos itens desse array já estão no DOM
let pdvListaFechada = false;      // lista escondida por clique fora (o texto e os resultados continuam guardados)
let pdvUltimoAdicionado = null;
let pdvAudio = null;
const pdvClientesCpf = new Map(); // id do cliente -> CPF/CNPJ, para autopreencher o documento na nota

/** Confere os 11 dígitos e os dois dígitos verificadores do CPF (mesmo algoritmo da função private.cpf_valido no banco). */
function cpfValido(v){
  const d = somenteDigitos(v);
  if(d.length !== 11) return false;
  if(/^(\d)\1{10}$/.test(d)) return false;
  let soma = 0;
  for(let i = 0; i < 9; i++) soma += Number(d[i]) * (10 - i);
  let resto = soma % 11;
  const dv1 = resto < 2 ? 0 : 11 - resto;
  if(dv1 !== Number(d[9])) return false;
  soma = 0;
  for(let i = 0; i < 10; i++) soma += Number(d[i]) * (11 - i);
  resto = soma % 11;
  const dv2 = resto < 2 ? 0 : 11 - resto;
  if(dv2 !== Number(d[10])) return false;
  return true;
}

/** Remove apenas a pontuação usual: letras e outros caracteres continuam inválidos. */
function normalizarDocumentoNota(v){
  return String(v ?? '').replace(/[.\/\-\s]/g, '');
}
function cnpjValido(v){
  const d = normalizarDocumentoNota(v);
  if(!/^\d{14}$/.test(d) || /^(\d)\1{13}$/.test(d)) return false;
  const pesos = [[5,4,3,2,9,8,7,6,5,4,3,2],[6,5,4,3,2,9,8,7,6,5,4,3,2]];
  return pesos.every((lista, etapa) => {
    const soma = lista.reduce((total, peso, i) => total + Number(d[i]) * peso, 0);
    const resto = soma % 11;
    return Number(d[12 + etapa]) === (resto < 2 ? 0 : 11 - resto);
  });
}
function documentoNotaValido(v){
  const d = normalizarDocumentoNota(v);
  return /^\d{11}$/.test(d) ? cpfValido(d) : cnpjValido(d);
}
/** Documento opcional: aceita CPF ou CNPJ com os dígitos verificadores corretos. */
function pdxValidarCpfNota(){
  const campo = $('pdv-cpf-nota');
  const erro = $('pdx-cpf-nota-erro');
  const d = normalizarDocumentoNota(campo.value);
  const valido = !d || documentoNotaValido(d);
  campo.classList.toggle('pdx-cpf-nota-invalida', !valido);
  campo.setAttribute('aria-invalid', String(!valido));
  erro.textContent = valido ? '' : 'CPF ou CNPJ inválido';
  return valido;
}

const PDV_COLUNAS = 'id, nome, codigo, gtin, preco_venda, quantidade_estoque, unidade_comercial';
const PDV_CACHE_MS = 30000;

const pdvFila = [];           // leituras aguardando consulta (nenhum bip é perdido se o operador for rápido)
let pdvProcessando = false;
// Pagamento misto/parcial (Migration 028): pagamentos já lançados na venda em andamento, em CENTAVOS
// inteiros — [{ forma: 'Pix', centavos: 1500 }]. Só existe em memória até FINALIZAR (nada é gravado
// antes); remover uma forma aqui não exige estorno. pdvTotalCentavosRef = total vigente da venda.
let pdvPagamentos = [];
let pdvNotaPrazo = false;
let pdvFinalizando = false;
let pdvTotalCentavosRef = 0;
const PDV_MAX_PAGAMENTOS = 10; // mesmo limite validado no servidor (registrar_venda_mista)
const PDV_FORMA_ROTULO = { 'Pix': 'PIX' }; // texto exibido na lista; o valor enviado é sempre o nome da forma

const pdvEhCodigoDeBarras = (t) => /^\d{8,14}$/.test(t);

function focarCampoPdvSeLivre(){
  const input = $('pdv-busca-produto');
  if(document.activeElement === document.body || document.activeElement === input) focarCampoPdv();
}

function focarCampoPdv(){
  setTimeout(() => {
    if($('view-pdv').classList.contains('hidden')) return;
    if(document.querySelector('#dialog-cupom-pos-venda[open], .pdx-modal:not(.hidden)')) return; // com um painel aberto, o foco é dele
    $('pdv-busca-produto').focus();
  }, 0);
}

async function prepararPdv(){
  pdvCache.clear();
  pdxIniciar();    // cabeçalho, relógio, forma de pagamento e atalhos
  carregarPermissaoSemEstoquePdv();   // configuração da empresa (sem a Migration 004 continua bloqueando, como antes)
  focarCampoPdv(); // o campo já fica pronto para receber a leitura, sem clicar

  const { data: clientesData } = await buscarTodos(() =>
    supabase.from('clientes').select('id, nome, cpf').order('nome', { ascending: true }).order('id', { ascending: true }));

  const select = $('pdv-cliente');
  const selecionado = select.value;
  select.innerHTML = '<option value="">Consumidor Final</option>';
  pdvClientesCpf.clear();
  (clientesData || []).forEach(c => {
    const opt = document.createElement('option');
    opt.value = c.id;
    opt.textContent = c.nome;
    select.appendChild(opt);
    if(c.cpf) pdvClientesCpf.set(c.id, normalizarDocumentoNota(c.cpf));
  });
  if(selecionado) select.value = selecionado;
  pdxAtualizarClienteRotulo();
}

async function carregarPermissaoSemEstoquePdv(){
  try {
    const { data, error } = await supabase.from('configuracoes_empresa').select('permitir_venda_sem_estoque').maybeSingle();
    pdvPermitirSemEstoque = !error && !!(data && data.permitir_venda_sem_estoque);
  } catch(e){ pdvPermitirSemEstoque = false; }
}

function beepPdv(){
  try {
    pdvAudio = pdvAudio || new (window.AudioContext || window.webkitAudioContext)();
    if(pdvAudio.state === 'suspended') pdvAudio.resume();
    const osc = pdvAudio.createOscillator();
    const ganho = pdvAudio.createGain();
    osc.frequency.value = 180;
    ganho.gain.value = 0.06;
    osc.connect(ganho); ganho.connect(pdvAudio.destination);
    osc.start(); osc.stop(pdvAudio.currentTime + 0.25);
  } catch(e){ /* sem áudio: segue sem som */ }
}

function pdvMensagem(html, tipo = 'error'){
  $('pdv-msg').innerHTML = html ? `<div class="msg ${tipo}">${html}</div>` : '';
}

// ----- Vender a granel (produtos.venda_granel, Migration 035) -----
// O preço continua POR unidade comercial (R$ 10,00 / KG) e o total é preço × quantidade; a quantidade
// decimal (até 3 casas) já é aceita pelo banco e pela NFC-e. O flag só decide a interface: produto a
// granel pede a quantidade/peso antes de entrar no cupom e mostra o preço com a unidade.
function pdvEhGranel(produto){
  return !!produto && produto.venda_granel === true;
}
function pdvRotuloPreco(produto){
  const base = formatarReais(produto.preco_venda);
  return pdvEhGranel(produto) && produto.unidade_comercial ? `${base} / ${produto.unidade_comercial}` : base;
}
// Produto normal: adiciona direto, como sempre. Produto a granel: abre o modal de quantidade/peso
// (o cupom só recebe o item quando o operador confirma). Devolve true só se já adicionou.
function pdvAdicionarOuPedirGranel(produto, qtd){
  if(!pdvEhGranel(produto)) return adicionarProdutoAoCarrinho(produto, qtd);
  pdxAbrirAdicionar(produto, null, qtd);
  return false;
}

// ----- localizar produto -----
function pdvCacheGet(chave){
  const e = pdvCache.get(chave);
  return e && Date.now() - e.ts < PDV_CACHE_MS ? e.produto : null;
}
function pdvCacheSet(produto){
  const ts = Date.now();
  if(produto.gtin) pdvCache.set('g:' + chaveGtin(produto.gtin), { produto, ts });
  if(produto.codigo) pdvCache.set('c:' + produto.codigo, { produto, ts });
}

// Consulta de produtos DO PDV. Usa a RPC pdv_produtos_consultar (Migration 005), que devolve só as colunas de
// venda — NUNCA preço de custo — e funciona para quem tem apenas o módulo PDV (que não lê a tabela produtos).
// Se o banco ainda não tem a RPC (sem a Migration 005), cai na consulta direta de antes (só as colunas do PDV).
let pdvRpcConsulta = null;   // null = ainda não sabe; true = RPC ok; false = RPC inexistente
async function pdvConsultarProdutos({ ids, gtins, codigo, busca, limite } = {}){
  if(pdvRpcConsulta !== false){
    const args = { p_limite: limite || 10 };
    if(ids) args.p_ids = ids;
    if(gtins && gtins.length) args.p_gtins = gtins;
    if(codigo) args.p_codigo = codigo;
    if(busca) args.p_busca = busca;
    const { data, error } = await supabase.rpc('pdv_produtos_consultar', args);
    if(!error){ pdvRpcConsulta = true; return data || []; }
    if(pdvRpcConsulta === true || !pdxRpcInexistente(error)) throw error;
    pdvRpcConsulta = false;
  }
  let q = supabase.from('produtos').select(recursos.vendaGranel ? PDV_COLUNAS + ', venda_granel' : PDV_COLUNAS);
  if(recursos.produtoAtivo) q = q.eq('ativo', true);   // produto inativo nunca aparece para nova venda
  if(ids){
    q = q.in('id', ids);
  } else {
    const filtros = [];
    if(gtins && gtins.length) filtros.push(`gtin.in.(${gtins.join(',')})`);
    if(codigo) filtros.push(`codigo.eq.${valorFiltro(codigo)}`, `referencia.eq.${valorFiltro(codigo)}`);
    if(busca){ const t = termoSeguro(busca); if(t) filtros.push(`nome.ilike.%${t}%`, `codigo.ilike.%${t}%`, `gtin.ilike.%${t}%`, `referencia.ilike.%${t}%`); }
    if(!filtros.length) return [];
    q = q.or(filtros.join(',')).order('nome', { ascending: true }).limit(limite || 10);
  }
  const { data, error } = await q;
  if(error) throw error;
  return data || [];
}

// Busca EXATA por código de barras (com/sem zeros à esquerda) ou por código interno.
async function buscarProdutoPorCodigo(texto){
  const soNumeros = /^\d+$/.test(texto);
  const chaveG = soNumeros ? chaveGtin(texto) : '';
  if(chaveG){ const c = pdvCacheGet('g:' + chaveG); if(c) return c; }
  const porCodigo = pdvCacheGet('c:' + texto);
  if(porCodigo) return porCodigo;

  const variantes = chaveG ? variantesGtin(texto) : [];
  const lista = await pdvConsultarProdutos({ gtins: variantes, codigo: texto, limite: 10 });
  // o código de barras tem prioridade sobre o código interno
  const produto = (chaveG && lista.find(p => p.gtin && chaveGtin(p.gtin) === chaveG)) || lista.find(p => p.codigo === texto) || lista[0] || null;
  if(produto) pdvCacheSet(produto);
  return produto;
}

async function pesquisarProdutosPdv(termo){
  const t = termoSeguro(termo);
  if(!t) return [];
  return await pdvConsultarProdutos({ busca: t, limite: 8 });
}

// ----- busca paginada (nome/código/GTIN em qualquer parte, sem diferenciar maiúsculas) -----
// Devolve { itens, total, limitada }. Com a Migration 039 o banco pagina e informa o total; sem ela, cai na
// consulta antiga (no máximo 50 produtos, sem próxima página) e marca "limitada" para o PDV avisar.
async function pdvBuscarPagina(termo, offset){
  const bruto = String(termo || '').replace(/\s+/g, ' ').trim();
  if(!bruto) return { itens: [], total: 0, limitada: false };
  if(pdvRpcBuscar !== false){
    const { data, error } = await supabase.rpc('pdv_produtos_buscar', { p_busca: bruto, p_limite: PDV_PAGINA_BUSCA, p_offset: offset });
    if(!error){
      pdvRpcBuscar = true;
      const linhas = data || [];
      const total = linhas.length ? (Number(linhas[0].total) || linhas.length) : 0;
      return { itens: linhas.map(({ total: _t, ...p }) => p), total, limitada: false };
    }
    if(pdvRpcBuscar === true || !pdxRpcInexistente(error)) throw error;
    pdvRpcBuscar = false;
  }
  if(offset > 0) return { itens: [], total: 0, limitada: true };
  const t = termoSeguro(bruto);
  const itens = t ? await pdvConsultarProdutos({ busca: t, limite: 50 }) : [];
  return { itens, total: itens.length, limitada: itens.length >= 50 };
}

// Coloca a primeira página (ou uma nova busca) na tela.
function pdvDefinirResultados(termo, res){
  pdvBuscaTermo = termo;
  pdvResultadosAtuais = res.itens;
  pdvBuscaTotal = res.total;
  pdvBuscaOffset = res.itens.length;
  pdvBuscaLimitada = !!res.limitada;
  pdvBuscaErroMais = false;
  pdvBuscaTemMais = !res.limitada && res.itens.length > 0 && res.itens.length < res.total;
}

// Carrega a próxima página e a acrescenta ao FIM da lista atual (nada é substituído nem perdido).
function pdvCarregarMaisBusca(){
  const ref = pdvResultadosAtuais;
  if(pdvBuscaCarregandoRef === ref && pdvBuscaPromessa) return pdvBuscaPromessa;
  if(!pdvBuscaTemMais || ref.length === 0) return Promise.resolve(false);
  const seq = pdvBuscaSeq, termo = pdvBuscaTermo;
  pdvBuscaCarregandoRef = ref;
  pdvBuscaErroMais = false;
  renderResultadosPdv();
  const p = (async () => {
    try {
      const res = await pdvBuscarPagina(termo, pdvBuscaOffset);
      if(seq !== pdvBuscaSeq || ref !== pdvResultadosAtuais) return false;   // o operador digitou/limpou outra coisa
      const vistos = new Set(ref.map(x => x.id));
      res.itens.forEach(x => { if(!vistos.has(x.id)) ref.push(x); });        // sem duplicar se o cadastro mudou entre páginas
      pdvBuscaOffset += res.itens.length;
      if(res.total) pdvBuscaTotal = res.total;
      pdvBuscaTemMais = res.itens.length > 0 && pdvBuscaOffset < pdvBuscaTotal;
      return true;
    } catch(err){
      console.error(err);
      if(seq === pdvBuscaSeq && ref === pdvResultadosAtuais) pdvBuscaErroMais = true;
      return false;
    } finally {
      if(pdvBuscaCarregandoRef === ref){ pdvBuscaCarregandoRef = null; pdvBuscaPromessa = null; }
      if(ref === pdvResultadosAtuais) renderResultadosPdv();
    }
  })();
  pdvBuscaPromessa = p;
  return p;
}

// ----- resultados da busca manual -----
function pdvCriarItemResultado(p, idx){
  const div = document.createElement('div');
  div.className = 'search-result-item';
  div.dataset.idx = String(idx);
  div.title = [p.nome, p.gtin ? 'GTIN ' + p.gtin : ''].filter(Boolean).join(' · ');
  div.innerHTML = `
    <span class="sr-nome">${p.codigo ? `<strong>${escapeHtml(p.codigo)}</strong> — ` : ''}${escapeHtml(p.nome)}</span>
    <span class="sr-qtd">est. ${formatarQuantidade(p.quantidade_estoque)}</span>
    <span class="sr-preco">${pdvRotuloPreco(p)}</span>
  `;
  return div;
}

function pdvTextoRodape(){
  const n = pdvResultadosAtuais.length;
  if(pdvBuscaErroMais) return 'Não foi possível carregar mais produtos. Role a lista para tentar de novo.';
  if(pdvBuscaCarregandoRef === pdvResultadosAtuais) return `Carregando… (${n} de ${pdvBuscaTotal})`;
  if(pdvBuscaTemMais) return `${n} de ${pdvBuscaTotal} produtos — role para carregar mais`;
  if(pdvBuscaLimitada) return `Primeiros ${n} produtos — digite mais letras para refinar`;
  return `${n} produto${n === 1 ? '' : 's'}`;
}

function renderResultadosPdv(){
  const resultados = $('pdv-resultados');
  const lista = pdvResultadosAtuais;

  if(lista.length === 0){
    resultados.classList.add('hidden');
    resultados.innerHTML = '';
    pdvRenderRef = null; pdvRenderQtd = 0;
    pdvBuscaTemMais = false; pdvBuscaTotal = 0; pdvBuscaOffset = 0; pdvBuscaErroMais = false; pdvBuscaLimitada = false;
    atualizarPreviewPdv(null);
    return;
  }

  // Fechada por clique fora: mantém escondida (e não reabre sozinha quando uma busca/página chega depois do clique)
  if(pdvListaFechada){ resultados.classList.add('hidden'); return; }

  // Lista nova → desenha do zero. Mesma lista com itens a mais (próxima página) → só acrescenta os novos.
  let rodape = resultados.querySelector('.pdx-res-rodape');
  if(pdvRenderRef !== lista || !rodape){
    resultados.innerHTML = '';
    rodape = document.createElement('div');
    rodape.className = 'pdx-res-rodape';
    resultados.appendChild(rodape);
    pdvRenderRef = lista;
    pdvRenderQtd = 0;
    resultados.scrollTop = 0;
  }
  if(pdvRenderQtd < lista.length){
    const frag = document.createDocumentFragment();
    for(; pdvRenderQtd < lista.length; pdvRenderQtd++) frag.appendChild(pdvCriarItemResultado(lista[pdvRenderQtd], pdvRenderQtd));
    resultados.insertBefore(frag, rodape);
  }

  // seleção: só troca a classe "active" (sem redesenhar a lista a cada seta)
  const atual = resultados.querySelector('.search-result-item.active');
  const novo = pdvIndiceAtivo >= 0 ? resultados.children[pdvIndiceAtivo] : null;
  const novoItem = novo && novo.classList.contains('search-result-item') ? novo : null;
  if(atual && atual !== novoItem) atual.classList.remove('active');
  if(novoItem) novoItem.classList.add('active');

  rodape.textContent = pdvTextoRodape();
  resultados.classList.remove('hidden');
  atualizarPreviewPdv(lista[pdvIndiceAtivo] || lista[0]);

  // se a página não encheu a caixa (sem barra de rolagem), já busca a próxima
  if(pdvBuscaTemMais && !pdvBuscaErroMais && pdvBuscaCarregandoRef !== lista){
    requestAnimationFrame(() => {
      if(lista === pdvResultadosAtuais && resultados.clientHeight > 0 && resultados.scrollHeight <= resultados.clientHeight + 2) pdvCarregarMaisBusca();
    });
  }
}

// Mantém o item selecionado (teclado) visível, descontando o rodapé fixo.
function pdvRolarParaAtivo(){
  const c = $('pdv-resultados');
  const el = pdvIndiceAtivo >= 0 ? c.children[pdvIndiceAtivo] : null;
  if(!el || !el.classList.contains('search-result-item')) return;
  const rodape = c.querySelector('.pdx-res-rodape');
  const hRodape = rodape ? rodape.offsetHeight : 0;
  if(el.offsetTop < c.scrollTop) c.scrollTop = el.offsetTop;
  else if(el.offsetTop + el.offsetHeight > c.scrollTop + c.clientHeight - hRodape) c.scrollTop = el.offsetTop + el.offsetHeight - c.clientHeight + hRodape;
}

// clique do mouse num produto (um só ouvinte para a lista inteira; mantém o foco no campo)
$('pdv-resultados').addEventListener('mousedown', (e) => {
  const el = e.target.closest ? e.target.closest('.search-result-item') : null;
  if(el){
    e.preventDefault();
    const p = pdvResultadosAtuais[Number(el.dataset.idx)];
    if(p) confirmarAdicaoPdv(p);
  } else if(e.target.classList && e.target.classList.contains('pdx-res-rodape')){
    e.preventDefault();
  }
});
// carregamento progressivo conforme a rolagem
$('pdv-resultados').addEventListener('scroll', () => {
  const c = $('pdv-resultados');
  if(pdvBuscaTemMais && c.scrollTop + c.clientHeight >= c.scrollHeight - 120) pdvCarregarMaisBusca();
});

// Mostra de novo os resultados do texto que está no campo (clique no campo, F9, setas). Reaproveita a lista já
// carregada quando ela é do mesmo texto; senão refaz a busca. Só é chamada por ação do operador — foco
// automático do sistema (depois de fechar um painel, por exemplo) NÃO reabre a lista.
function pdvMostrarResultadosDoCampo(){
  const termo = $('pdv-busca-produto').value.trim();
  pdvListaFechada = false;
  if(!termo || pdvEhCodigoDeBarras(termo)) return;
  if(pdvResultadosAtuais.length && pdvBuscaTermo === termo){ renderResultadosPdv(); return; }
  executarBuscaPdv(termo, ++pdvBuscaSeq);
}

// Clique/toque FORA do campo e da lista fecha a lista (sem apagar o texto digitado).
document.addEventListener('pointerdown', (e) => {
  if($('view-pdv').classList.contains('hidden')) return;
  const alvo = e.target;
  if(alvo && alvo.closest && alvo.closest('#pdv-busca-produto, #pdv-resultados')) return;
  pdvListaFechada = true;   // vale também para busca ainda em andamento: o resultado que chegar depois não reabre a lista
  $('pdv-resultados').classList.add('hidden');
}, true);

// Voltar a clicar no campo reabre os resultados do texto digitado.
$('pdv-busca-produto').addEventListener('click', () => {
  if(pdvListaFechada || (pdvResultadosAtuais.length === 0 && $('pdv-busca-produto').value.trim())) pdvMostrarResultadosDoCampo();
});

function atualizarPreviewPdv(produto){
  pdvProdutoAtivo = produto || null;

  if(!produto){
    pdxResetPreview();
    return;
  }

  $('pdv-preview-nome').textContent = produto.nome;
  $('pdv-preview-sub').textContent = `${formatarQuantidade(produto.quantidade_estoque)} em estoque${produto.codigo ? ' · código ' + produto.codigo : ''}`;
  $('pdv-preview-preco').textContent = pdvRotuloPreco(produto);
}

// Mostra o último item lido (feedback visual para o operador que só olha o leitor).
function mostrarUltimoLidoPdv(produto){
  const item = pdvCarrinho.find(i => i.produto_id === produto.id);
  $('pdv-preview-nome').textContent = produto.nome;
  $('pdv-preview-sub').textContent = `Adicionado ao cupom · quantidade no cupom: ${item ? formatarQuantidade(item.quantidade) : 1}`;
  $('pdv-preview-preco').textContent = pdvRotuloPreco(produto);
  pdvProdutoAtivo = null; // o botão "Adicionar no cupom" só age sobre item escolhido na busca manual
}

function limparCampoPdv(){
  $('pdv-busca-produto').value = '';
  pdvBuscaSeq++; // descarta buscas que ainda estejam em andamento
  pdvListaFechada = false;
  pdvResultadosAtuais = [];
  pdvIndiceAtivo = -1;
  renderResultadosPdv();
}

function lerQtdPdv(){
  const n = pdxLerNumero($('pdv-qtd').value);   // aceita 1, 2,5 ou 0,350 (até 3 casas)
  return n > 0 ? n : 1;
}

// ----- adicionar ao cupom -----
// Validação de estoque (só avisa/bloqueia quando a empresa NÃO permite venda sem estoque).
// O servidor (registrar_venda) valida de novo na hora de finalizar: esta é só a primeira barreira, para o operador ver na hora.
function pdvValidarEstoque(produto, quantidade){
  if(pdvPermitirSemEstoque) return { ok: true };
  const disponivel = Number(produto.quantidade_estoque ?? 0);
  const existente = pdvCarrinho.find(i => i.produto_id === produto.id);
  const noCupom = existente ? existente.quantidade : 0;
  if(disponivel <= 0){
    return { ok: false, msg: `“${produto.nome}” está sem estoque (disponível: ${formatarQuantidade(disponivel)}).` };
  }
  if(noCupom + quantidade > disponivel + 1e-9){
    return { ok: false, msg: `Estoque insuficiente de “${produto.nome}”: disponível ${formatarQuantidade(disponivel)}${noCupom ? `, já no cupom ${formatarQuantidade(noCupom)}` : ''}, solicitado ${formatarQuantidade(quantidade)}.` };
  }
  return { ok: true };
}

function adicionarProdutoAoCarrinho(produto, quantidadeAdicionar = 1){
  if(cxFechadoCerto('PDV')){        // Controle de caixa: sem Caixa PDV aberto não há venda (o banco também recusa)
    pdvMensagem(escapeHtml(CX_MSG_PDV_FECHADO));
    beepPdv();
    cxPdvAtualizar();               // reconfere: se o caixa foi aberto em outro terminal, a próxima tentativa passa
    return false;
  }
  pdvMensagem('');
  const disponivel = Number(produto.quantidade_estoque ?? 0);

  const v = pdvValidarEstoque(produto, quantidadeAdicionar);
  if(!v.ok){
    pdvMensagem(escapeHtml(v.msg));
    beepPdv();
    return false;
  }

  const existente = pdvCarrinho.find(i => i.produto_id === produto.id);
  const atual = existente ? existente.quantidade : 0;
  const nova = Math.round((atual + quantidadeAdicionar) * 1000) / 1000;

  if(existente){
    existente.quantidade = nova;   // mesmo produto: soma na linha existente, sem criar linha nova
    existente.estoque_disponivel = disponivel;
    existente.preco_unitario = Number(produto.preco_venda);
  } else {
    pdvCarrinho.push({
      produto_id: produto.id,
      nome: produto.nome,
      codigo: produto.codigo,
      gtin: produto.gtin,
      preco_unitario: Number(produto.preco_venda),
      quantidade: nova,
      estoque_disponivel: disponivel,
      granel: pdvEhGranel(produto),
      unidade: produto.unidade_comercial || ''
    });
  }
  pdvUltimoAdicionado = produto.id;
  renderCarrinho();
  return true;
}

// Limite da linha do cupom: o estoque disponível, ou sem limite quando a empresa permite venda sem estoque.
function limiteQuantidadeItem(item){
  return pdvPermitirSemEstoque ? 999999 : item.estoque_disponivel;
}

// Escolha manual na lista de resultados (clique ou Enter em item destacado)
function confirmarAdicaoPdv(produto){
  const qtd = lerQtdPdv();
  const ok = pdvAdicionarOuPedirGranel(produto, qtd);
  $('pdv-qtd').value = 1;
  limparCampoPdv();
  if(ok) mostrarUltimoLidoPdv(produto);
  $('pdv-busca-produto').focus();
}

// Enter (ou Tab, que alguns leitores enviam) no campo de leitura
function tratarEnterPdv(){
  const texto = $('pdv-busca-produto').value.trim();
  if(!texto) return;
  const qtd = lerQtdPdv();
  const listaEscondida = pdvListaFechada;   // Enter é ação do operador: se a lista foi aberta por busca, ela volta a valer
  pdvListaFechada = false;

  if(!pdvEhCodigoDeBarras(texto) && !listaEscondida){
    // digitação manual: prefere o item com código exato; senão o destacado na lista
    const exato = pdvResultadosAtuais.find(p => p.codigo && p.codigo.toLowerCase() === texto.toLowerCase());
    const escolhido = exato || pdvResultadosAtuais[pdvIndiceAtivo] || pdvResultadosAtuais[0];
    if(escolhido){ confirmarAdicaoPdv(escolhido); return; }
  }

  // leitura por código: limpa o campo NA HORA (o próximo bip já pode ser digitado) e processa em fila
  $('pdv-qtd').value = 1;
  limparCampoPdv();
  pdvFila.push({ texto, qtd });
  processarFilaPdv();
}

async function processarFilaPdv(){
  if(pdvProcessando) return;
  pdvProcessando = true;
  while(pdvFila.length){
    const { texto, qtd } = pdvFila.shift();
    try {
      await resolverEAdicionarPdv(texto, qtd);
    } catch(err){
      console.error(err);
      pdvMensagem('Erro ao buscar o produto: ' + escapeHtml(err.message || err));
      beepPdv();
    }
  }
  pdvProcessando = false;
}

async function resolverEAdicionarPdv(texto, qtd){
  const produto = await buscarProdutoPorCodigo(texto);
  if(produto){
    if(pdvAdicionarOuPedirGranel(produto, qtd)){
      mostrarUltimoLidoPdv(produto);
      focarCampoPdvSeLivre();
    }
    return;
  }

  if(pdvEhCodigoDeBarras(texto)){
    pdvMensagem(`Código de barras <strong>${escapeHtml(texto)}</strong> não encontrado. Confira o campo GTIN no cadastro do produto.`);
    beepPdv();
    return;
  }

  // não é código exato: trata como pesquisa por nome
  const res = await pdvBuscarPagina(texto, 0);
  const lista = res.itens;
  if(lista.length === 1){
    if(pdvAdicionarOuPedirGranel(lista[0], qtd)) mostrarUltimoLidoPdv(lista[0]);
  } else if(lista.length === 0){
    pdvMensagem(`Nenhum produto encontrado para “${escapeHtml(texto)}”.`);
    beepPdv();
  } else {
    const input = $('pdv-busca-produto');
    if(input.value === '') input.value = texto;
    pdvDefinirResultados(texto, res);
    pdvIndiceAtivo = 0;
    renderResultadosPdv();
  }
}

// ----- eventos do campo de leitura / busca -----
async function executarBuscaPdv(termo, seq){
  if(seq !== pdvBuscaSeq) return; // não faz consulta de prefixo já substituído pelo código completo
  try {
    const res = await pdvBuscarPagina(termo, 0);
    if(seq !== pdvBuscaSeq) return; // o operador já digitou/bipou outra coisa
    pdvDefinirResultados(termo, res);
    pdvIndiceAtivo = res.itens.length ? 0 : -1;
    renderResultadosPdv();
  } catch(err){
    console.error(err);
  }
}
const executarBuscaPdvComAtraso = debounce(executarBuscaPdv, 180);
const executarBuscaNumericaPdvComAtraso = debounce(executarBuscaPdv, 280);

$('pdv-busca-produto').addEventListener('input', (e) => {
  const termo = e.target.value.trim();
  pdvListaFechada = false;   // digitar de novo = o operador quer ver os resultados
  pdvIndiceAtivo = -1;
  const seq = ++pdvBuscaSeq;

  // vazio, ou "cara" de código de barras (o Enter resolve): não abre lista de pesquisa
  if(termo === '' || pdvEhCodigoDeBarras(termo)){
    pdvResultadosAtuais = [];
    renderResultadosPdv();
    return;
  }
  if(/^\d+$/.test(termo)){
    pdvResultadosAtuais = [];
    renderResultadosPdv();
    executarBuscaNumericaPdvComAtraso(termo, seq);
  } else executarBuscaPdvComAtraso(termo, seq);
});

$('pdv-busca-produto').addEventListener('keydown', (e) => {
  if(e.key === 'Enter'){
    e.preventDefault();
    tratarEnterPdv();
    return;
  }
  if(e.key === 'Tab' && pdvEhCodigoDeBarras(e.target.value.trim())){
    e.preventDefault();
    tratarEnterPdv();
    return;
  }
  if(pdvListaFechada && (e.key === 'ArrowDown' || e.key === 'ArrowUp')){ e.preventDefault(); pdvMostrarResultadosDoCampo(); return; }
  if(pdvResultadosAtuais.length === 0) return;

  if(e.key === 'ArrowDown'){
    e.preventDefault();
    const prox = pdvIndiceAtivo + 1;
    if(prox < pdvResultadosAtuais.length){
      pdvIndiceAtivo = prox;
      renderResultadosPdv();
      pdvRolarParaAtivo();
      if(pdvBuscaTemMais && pdvResultadosAtuais.length - prox <= 5) pdvCarregarMaisBusca();   // adianta a próxima página
    } else if(pdvBuscaTemMais){
      // fim dos itens já carregados: busca a próxima página e segue para o próximo produto
      const lista = pdvResultadosAtuais;
      pdvCarregarMaisBusca().then((ok) => {
        if(ok && lista === pdvResultadosAtuais && prox < lista.length){ pdvIndiceAtivo = prox; renderResultadosPdv(); pdvRolarParaAtivo(); }
      });
    } else {
      pdvIndiceAtivo = 0;
      renderResultadosPdv();
      pdvRolarParaAtivo();
    }
  } else if(e.key === 'ArrowUp'){
    e.preventDefault();
    pdvIndiceAtivo = (pdvIndiceAtivo - 1 + pdvResultadosAtuais.length) % pdvResultadosAtuais.length;
    renderResultadosPdv();
    pdvRolarParaAtivo();
  } else if(e.key === 'Escape'){
    pdvResultadosAtuais = [];
    pdvIndiceAtivo = -1;
    renderResultadosPdv();
  }
});

$('btn-adicionar-pdv').addEventListener('click', () => {
  if(pdvProdutoAtivo) confirmarAdicaoPdv(pdvProdutoAtivo);
  else if($('pdv-busca-produto').value.trim()) tratarEnterPdv();   // código digitado/bipado: mesmo caminho do Enter
  else $('pdv-busca-produto').focus();
});

// Se o foco "escapar" do campo (ex.: depois de clicar num botão), o primeiro caractere digitado
// pelo leitor devolve o foco ao campo — assim nenhuma leitura se perde.
document.addEventListener('keydown', (e) => {
  if($('view-pdv').classList.contains('hidden')) return;
  if(e.ctrlKey || e.metaKey || e.altKey || !e.key || e.key.length !== 1) return;
  if(document.querySelector('#dialog-cupom-pos-venda[open], .modal-overlay:not(.hidden), .imp-overlay, .pdx-modal:not(.hidden)')) return;
  const el = document.activeElement;
  const tag = el && el.tagName;
  if(tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || (el && el.isContentEditable)) return;
  $('pdv-busca-produto').focus();
});

// ----- cupom -----
function alterarQuantidadeCarrinho(idx, delta){
  const item = pdvCarrinho[idx];
  if(!item) return;

  // a granel os botões − / + andam de 0,100 em 0,100 (3 casas, sem erro de ponto flutuante); demais produtos: de 1 em 1, como sempre
  let nova = item.granel ? Math.round((item.quantidade + delta * 0.1) * 1000) / 1000 : item.quantidade + delta;
  if(nova < (item.granel ? 0.001 : 1)) nova = item.granel ? 0.001 : 1;
  if(nova > limiteQuantidadeItem(item)){
    nova = limiteQuantidadeItem(item);
    pdvMensagem(`Quantidade limitada ao estoque disponível de “${escapeHtml(item.nome)}” (${formatarQuantidade(item.estoque_disponivel)}).`);
  }
  item.quantidade = nova;
  renderCarrinho();
}

function renderCarrinho(){
  const container = $('pdv-carrinho');
  $('pdx-itens').textContent = pdvCarrinho.length === 1 ? '1 item' : `${pdvCarrinho.length} itens`;

  if(pdvCarrinho.length === 0){
    container.innerHTML = '<div class="cart-empty">Nenhum item no cupom ainda.</div>';
    atualizarTotalPdv();
    return;
  }

  container.innerHTML = '';
  pdvCarrinho.forEach((item, idx) => {
    const row = document.createElement('div');
    row.className = 'cart-row' + (item.produto_id === pdvUltimoAdicionado ? ' flash' : '');

    row.innerHTML = `
      <span>${escapeHtml(item.nome)}${item.codigo || item.gtin ? `<br><span class="sr-qtd">${[item.codigo, item.gtin].filter(Boolean).map(escapeHtml).join(' · ')}</span>` : ''}${item.granel ? `<br><span class="sr-qtd">${item.quantidade.toLocaleString('pt-BR', { minimumFractionDigits: 3, maximumFractionDigits: 3 })} ${escapeHtml(item.unidade || '')} × ${formatarReais(item.preco_unitario)}</span>` : ''}</span>
      <div class="qty-control">
        <button type="button" class="qty-menos" data-idx="${idx}">−</button>
        <input type="number" min="0.001" step="any" value="${item.quantidade}" data-idx="${idx}">
        <button type="button" class="qty-mais" data-idx="${idx}">+</button>
      </div>
      <span>${pdvRotuloPreco({ preco_venda: item.preco_unitario, venda_granel: item.granel, unidade_comercial: item.unidade })}</span>
      <span>${formatarReais(item.preco_unitario * item.quantidade)}</span>
      <button type="button" class="cart-remove" data-idx="${idx}" title="Remover">×</button>
    `;

    row.querySelector('.qty-menos').addEventListener('click', () => alterarQuantidadeCarrinho(idx, -1));
    row.querySelector('.qty-mais').addEventListener('click', () => alterarQuantidadeCarrinho(idx, 1));
    row.querySelector('input').addEventListener('change', (e) => {
      let val = Math.round((parseFloat(e.target.value) || 1) * 1000) / 1000;
      if(val > limiteQuantidadeItem(item)){
        val = limiteQuantidadeItem(item);
        pdvMensagem(`Quantidade limitada ao estoque disponível de “${escapeHtml(item.nome)}” (${formatarQuantidade(item.estoque_disponivel)}).`);
      }
      if(!(val > 0)) val = 1;
      item.quantidade = val;
      renderCarrinho();
    });
    row.querySelector('.cart-remove').addEventListener('click', () => {
      pdvCarrinho.splice(idx, 1);
      renderCarrinho();
      focarCampoPdv();
    });
    container.appendChild(row);
  });
  const linhaNova = container.querySelector('.cart-row.flash');
  if(linhaNova) linhaNova.scrollIntoView({ block: 'nearest' });   // o item recém-lido fica visível no cupom longo
  pdvUltimoAdicionado = null; // o destaque vale só para o render logo após a leitura

  atualizarTotalPdv();
}

function calcularSubtotalPdv(){
  return pdvCarrinho.reduce((s, i) => s + i.preco_unitario * i.quantidade, 0);
}

function atualizarTotalPdv(){
  const subtotal = calcularSubtotalPdv();

  const descontoInput = $('pdv-desconto');
  let desconto = parseFloat(descontoInput.value) || 0;
  if(desconto < 0) desconto = 0;
  if(desconto > subtotal) desconto = subtotal;
  descontoInput.value = desconto.toFixed(2);
  descontoInput.max = subtotal.toFixed(2);
  descontoInput.disabled = subtotal <= 0;

  $('pdv-subtotal').textContent = formatarReais(subtotal);

  // Total EXATO, calculado como o servidor calcula (ver pdvTotalCentavosServidor): é ele que o
  // operador vê e é contra ele que a soma dos pagamentos é conferida. Antes era "subtotal - desconto"
  // em ponto flutuante, que pode diferir em centavos do total gravado pelo servidor (cada item é
  // arredondado separadamente depois de aplicado o fator de desconto).
  const totalCentavos = pdvTotalCentavosServidor(pdvMontarItensVenda());
  $('pdv-total').textContent = pdvCentavosParaReais(totalCentavos);
  $('pdx-fin-total').textContent = pdvCentavosParaReais(totalCentavos);

  // Se o total mudou depois de lançar pagamentos (item novo/removido, quantidade, desconto), os
  // pagamentos antigos deixam de valer: são removidos e o operador é avisado.
  if(pdvPagamentos.length > 0 && totalCentavos !== pdvTotalCentavosRef){
    pdvPagamentos = [];
    if(totalCentavos > 0){
      pdvMensagem('O total da venda mudou. Os pagamentos já lançados foram removidos — lance-os novamente.');
    }
  }
  pdvTotalCentavosRef = totalCentavos;
  atualizarPainelPagamentoPdv();
}

$('pdv-desconto').addEventListener('input', atualizarTotalPdv);

// ---------- PDV: pagamento misto/parcial (Migration 028 — public.registrar_venda_mista) ----------
// Tudo em CENTAVOS inteiros: nenhum cálculo de dinheiro usa ponto flutuante (só a exibição e o
// envio final dividem por 100 uma única vez).
function pdvCentavosParaTexto(c){ return (c / 100).toFixed(2).replace('.', ','); } // 1128 -> "11,28"
function pdvCentavosParaReais(c){ return formatarReais(c / 100); }

// "15", "15,5", "15.50", "1.234,56", "R$ 15,00" -> centavos inteiros; null se inválido (mais de duas
// casas decimais, texto, vazio...). Com vírgula, pontos são separador de milhar.
function pdvParseValorCentavos(txt){
  let t = String(txt ?? '').replace(/R\$/gi, '').replace(/\s/g, '');
  if(!t) return null;
  if(t.includes(',')) t = t.replace(/\./g, '').replace(',', '.');
  if(!/^\d{1,9}(\.\d{1,2})?$/.test(t)) return null;
  const [inteiro, dec = ''] = t.split('.');
  return parseInt(inteiro, 10) * 100 + parseInt((dec + '00').slice(0, 2), 10);
}

// Itens exatamente como são enviados ao servidor: o desconto vira um fator aplicado ao preço de cada
// item (mesma fórmula que o PDV sempre usou). Usada tanto no cálculo do total quanto no envio.
function pdvMontarItensVenda(){
  const subtotal = calcularSubtotalPdv();
  const desconto = Math.min(parseFloat($('pdv-desconto').value) || 0, subtotal);
  const fatorDesconto = subtotal > 0 ? (subtotal - desconto) / subtotal : 1;
  return pdvCarrinho.map(i => ({
    produto_id: i.produto_id,
    quantidade: i.quantidade,
    preco_unitario: Math.round(i.preco_unitario * fatorDesconto * 100) / 100
  }));
}

// Replica o total que public.registrar_venda grava em vendas.total: para cada item,
// subtotal = round(round(quantidade, 4) * round(preço, 2), 2) (arredondamento "meio para cima"),
// somados. Em inteiros: quantidade em décimos de milésimo × preço em centavos ÷ 10.000.
function pdvTotalCentavosServidor(itens){
  let total = 0;
  for(const it of itens){
    const q = Math.round(it.quantidade * 10000);
    const p = Math.round(it.preco_unitario * 100);
    total += Math.floor((q * p + 5000) / 10000);
  }
  return total;
}

function pdvSomaPagamentos(){
  return pdvPagamentos.reduce((s, p) => s + p.centavos, 0);
}

function pdvErroPagamento(texto){
  $('pdx-pag-erro').textContent = texto || '';
}

function pdvClienteCadastradoId(){
  const sel = $('pdv-cliente');
  const opt = sel.options[sel.selectedIndex];
  return opt && !opt.disabled && opt.value && opt.value === sel.value ? opt.value : null;
}

// Redesenha lista, restante, campo de valor e estado dos botões (inclusive o FINALIZAR) a partir
// do estado atual (pdvCarrinho + pdvPagamentos). Chamada sempre que algo disso muda.
function atualizarPainelPagamentoPdv(){
  const total = pdvTotalCentavosRef;
  const restante = total - pdvSomaPagamentos();
  const temVenda = pdvCarrinho.length > 0 && total > 0;
  if(!temVenda) pdvNotaPrazo = false;

  const lista = $('pdx-pag-lista');
  lista.innerHTML = '';
  pdvPagamentos.forEach((p, idx) => {
    const row = document.createElement('div');
    row.className = 'pdx-pag-item';
    row.innerHTML = `<span class="pdx-pag-txt">${escapeHtml(PDV_FORMA_ROTULO[p.forma] || p.forma)} — ${pdvCentavosParaReais(p.centavos)}</span>` +
      `<button type="button" title="Remover este pagamento" aria-label="Remover pagamento">×</button>`;
    row.querySelector('button').addEventListener('click', () => pdvRemoverPagamento(idx));
    lista.appendChild(row);
  });
  if(pdvNotaPrazo){
    const row = document.createElement('div');
    row.className = 'pdx-pag-item';
    row.textContent = `Nota a Prazo — Em aberto: ${pdvCentavosParaReais(total)}. Recebido: R$ 0,00.`;
    lista.appendChild(row);
  }

  $('pdx-pag-restante').textContent = pdvCentavosParaReais(Math.max(restante, 0));

  const podeAdicionar = temVenda && restante > 0 && pdvPagamentos.length < PDV_MAX_PAGAMENTOS;
  document.querySelectorAll('#pdx-pagto .pdx-pg').forEach(b => {
    b.disabled = pdvFinalizando || (b.dataset.notaPrazo ? !temVenda || pdvPagamentos.length > 0 : !podeAdicionar || pdvNotaPrazo);
  });
  $('pdv-nota-prazo').setAttribute('aria-pressed', String(pdvNotaPrazo));
  const campo = $('pdv-valor-forma');
  campo.disabled = !podeAdicionar || pdvNotaPrazo || pdvFinalizando;
  campo.value = !campo.disabled ? pdvCentavosParaTexto(restante) : '';

  if(pdvCarrinho.length > 0 && total <= 0){
    pdvErroPagamento('O total da venda é R$ 0,00: não há valor a receber, então ela não pode ser finalizada aqui.');
  } else if(pdvNotaPrazo && !pdvClienteCadastradoId()){
    pdvErroPagamento('Nota a Prazo exige um cliente cadastrado. Selecione o cliente.');
  } else if(temVenda && restante > 0 && pdvPagamentos.length >= PDV_MAX_PAGAMENTOS){
    pdvErroPagamento(`Limite de ${PDV_MAX_PAGAMENTOS} formas de pagamento por venda atingido. Remova uma para continuar.`);
  } else {
    pdvErroPagamento('');
  }

  // FINALIZAR só com pagamentos lançados e Restante exatamente zero.
  $('btn-finalizar-venda').disabled = pdvFinalizando || !(temVenda && (pdvNotaPrazo
    ? pdvPagamentos.length === 0 && !!pdvClienteCadastradoId()
    : restante === 0 && pdvPagamentos.length > 0));
}

let pdvDinheiroSaldo = 0;
function pdvAtualizarTroco(){
  const pago = pdvParseValorCentavos($('pdx-dinheiro-recebido').value);
  $('pdx-dinheiro-troco').textContent = pdvCentavosParaReais(Math.max(0, (pago || 0) - pdvDinheiroSaldo));
  $('pdx-dinheiro-confirmar').disabled = !(pago > 0);
}
function pdvAbrirDinheiro(saldo){
  pdvDinheiroSaldo = saldo;
  $('pdx-dinheiro-saldo').textContent = pdvCentavosParaReais(saldo);
  const input = $('pdx-dinheiro-recebido');
  input.value = $('pdv-valor-forma').value;
  pdvAtualizarTroco();
  $('pdx-modal-dinheiro').classList.remove('hidden');
  input.focus(); input.select();
}
function pdvFecharDinheiro(){
  $('pdx-modal-dinheiro').classList.add('hidden');
  pdvDinheiroSaldo = 0;
}
function pdvCancelarDinheiro(){
  pdvFecharDinheiro();
  const botao = document.querySelector('#pdx-pagto [data-forma="Dinheiro"]');
  if(botao && !botao.disabled) botao.focus();
  else focarCampoPdv();
}
function pdvConfirmarDinheiro(){
  if($('pdx-modal-dinheiro').classList.contains('hidden')) return;
  const pago = pdvParseValorCentavos($('pdx-dinheiro-recebido').value);
  if(!(pago > 0)) return;
  const saldo = pdvDinheiroSaldo;
  pdvFecharDinheiro();
  pdvAdicionarPagamento('Dinheiro', pago, saldo);
}
$('pdx-dinheiro-recebido').addEventListener('input', pdvAtualizarTroco);
$('pdx-dinheiro-recebido').addEventListener('keydown', e => {
  if(e.key !== 'Enter') return;
  e.preventDefault(); e.stopPropagation();
  if(!e.repeat) pdvConfirmarDinheiro();
});
$('pdx-dinheiro-cancelar').addEventListener('click', pdvCancelarDinheiro);
$('pdx-dinheiro-confirmar').addEventListener('click', pdvConfirmarDinheiro);

// Clique em Dinheiro confirma o valor recebido antes de lançar; outras formas continuam iguais.
function pdvAdicionarPagamento(forma, recebido, saldoEsperado){
  if(pdvNotaPrazo || pdvFinalizando) return;
  pdvErroPagamento('');
  if(pdvCarrinho.length === 0) return;

  // O total pode ter mudado sem passar por atualizarTotalPdv: recalcula antes de validar.
  const totalAgora = pdvTotalCentavosServidor(pdvMontarItensVenda());
  if(totalAgora !== pdvTotalCentavosRef){ atualizarTotalPdv(); return; }

  const restante = totalAgora - pdvSomaPagamentos();
  if(restante <= 0){ pdvErroPagamento('Não há valor restante a receber.'); return; }
  if(pdvPagamentos.length >= PDV_MAX_PAGAMENTOS){
    pdvErroPagamento(`Limite de ${PDV_MAX_PAGAMENTOS} formas de pagamento por venda atingido.`);
    return;
  }

  const campo = $('pdv-valor-forma');
  if(forma === 'Dinheiro' && recebido === undefined){ pdvAbrirDinheiro(restante); return; }
  if(forma === 'Dinheiro' && restante !== saldoEsperado){
    pdvErroPagamento('O saldo mudou. Confira a venda e informe o valor novamente.');
    return;
  }
  const centavos = forma === 'Dinheiro' ? Math.min(recebido, restante) : pdvParseValorCentavos(campo.value);
  if(centavos === null){
    pdvErroPagamento('Informe um valor válido, com no máximo duas casas decimais (ex.: 15,00).');
    campo.focus(); campo.select();
    return;
  }
  if(centavos <= 0){
    pdvErroPagamento('O valor deve ser maior que zero.');
    campo.focus(); campo.select();
    return;
  }
  if(centavos > restante){
    pdvErroPagamento(`O valor não pode ser maior que o restante (${pdvCentavosParaReais(restante)}).`);
    campo.focus(); campo.select();
    return;
  }

  pdvPagamentos.push({ forma, centavos });
  atualizarPainelPagamentoPdv();
  if(forma === 'Dinheiro' && recebido > restante) pdvErroPagamento('Troco: ' + pdvCentavosParaReais(recebido - restante));   // lista, Restante e campo preenchido de novo com o restante
  if(totalAgora - pdvSomaPagamentos() > 0){
    campo.focus(); campo.select();
  } else {
    $('btn-finalizar-venda').focus();
  }
}

function pdvRemoverPagamento(idx){
  if(idx < 0 || idx >= pdvPagamentos.length) return;
  pdvPagamentos.splice(idx, 1);
  atualizarPainelPagamentoPdv();
  const campo = $('pdv-valor-forma');
  if(!campo.disabled){ campo.focus(); campo.select(); }
}

document.querySelectorAll('#pdx-pagto .pdx-pg').forEach(b => {
  b.addEventListener('click', () => {
    if(!b.dataset.notaPrazo){ pdvAdicionarPagamento(b.dataset.forma); return; }
    if(pdvFinalizando || pdvPagamentos.length || !pdvCarrinho.length) return;
    if(!pdvClienteCadastradoId()){ pdvErroPagamento('Nota a Prazo exige um cliente cadastrado. Selecione o cliente.'); pdxAbrirCliente(); return; }
    pdvNotaPrazo = !pdvNotaPrazo;
    atualizarPainelPagamentoPdv();
  });
});
$('pdv-cliente').addEventListener('change', atualizarPainelPagamentoPdv);
$('pdv-valor-forma').addEventListener('keydown', (e) => {
  if(e.key === 'Enter') e.preventDefault(); // a forma é escolhida clicando no botão correspondente
});

$('btn-limpar-venda').addEventListener('click', () => {
  if(pdvCarrinho.length === 0) return;
  const confirmar = confirm('Deseja realmente limpar esta venda? Todos os itens do carrinho serão removidos.');
  if(!confirmar) return;

  pdvCarrinho = [];
  $('pdv-desconto').value = '0';
  pdvMensagem('');
  renderCarrinho();
  $('pdv-busca-produto').focus();
});

function pdvPrazoLerTentativa(){
  const raw = sessionStorage.getItem('florest.pdv.prazo.' + acesso.userId);
  return raw ? JSON.parse(raw) : null;
}
function pdvPrazoSalvarTentativa(tentativa){
  const chave = 'florest.pdv.prazo.' + acesso.userId;
  if(tentativa) sessionStorage.setItem(chave, JSON.stringify(tentativa));
  else sessionStorage.removeItem(chave);
}
$('btn-finalizar-venda').addEventListener('click', async () => {
  if(pdvCarrinho.length === 0 || pdvFinalizando) return;
  const notaPrazo = pdvNotaPrazo;

  // CPF/CNPJ na nota é opcional; o documento informado precisa ser válido antes de finalizar.
  if(!pdxValidarCpfNota()){
    pdvMensagem('CPF ou CNPJ informado na nota é inválido. Corrija ou apague o campo antes de finalizar.');
    $('pdv-cpf-nota').focus();
    return;
  }
  const cpfNota = normalizarDocumentoNota($('pdv-cpf-nota').value) || null;

  const clienteId = $('pdv-cliente').value || null;
  if(notaPrazo && !pdvClienteCadastradoId()){ pdvErroPagamento('Nota a Prazo exige um cliente cadastrado. Selecione o cliente.'); pdxAbrirCliente(); return; }

  // Itens (mesma fórmula de desconto de sempre) e conferência FINAL em centavos: a venda só segue
  // com pelo menos um pagamento lançado e soma dos pagamentos exatamente igual ao total.
  const itensParaEnviar = pdvMontarItensVenda();
  const totalCentavos = pdvTotalCentavosServidor(itensParaEnviar);
  const restanteCentavos = totalCentavos - pdvSomaPagamentos();
  if(totalCentavos <= 0 || (notaPrazo ? pdvPagamentos.length > 0 : pdvPagamentos.length === 0 || restanteCentavos !== 0)){
    pdvMensagem(restanteCentavos > 0
      ? `Ainda falta receber ${pdvCentavosParaReais(restanteCentavos)}. Lance o restante antes de finalizar.`
      : 'Lance o pagamento da venda antes de finalizar.');
    atualizarTotalPdv();
    return;
  }
  // Pagamentos no formato da Migration 028: [{ forma_pagamento, valor }]. Valor = centavos ÷ 100
  // (divisão inteira exata → serializa com no máximo 2 casas, como o servidor exige).
  const pagamentosParaEnviar = pdvPagamentos.map(p => ({ forma_pagamento: p.forma, valor: p.centavos / 100 }));

  let tentativa = null, prazoJaPendente = false;
  try {
    try { tentativa = pdvPrazoLerTentativa(); } catch(e){ if(notaPrazo) throw e; }
    prazoJaPendente = !!tentativa;
    const assinatura = JSON.stringify({ clienteId, itens: itensParaEnviar, cpfNota });
    if(tentativa && (!notaPrazo || tentativa.assinatura !== assinatura)){
      pdvMensagem('Há uma Nota a Prazo com resposta pendente. Confira o histórico antes de iniciar outra venda. Para consultar o resultado, repita a mesma tentativa com os mesmos dados.'); return;
    }
    if(notaPrazo){
      if(!confirm(`Confirmar Nota a Prazo integral de ${pdvCentavosParaReais(totalCentavos)} para o cliente selecionado? Nenhum valor será recebido agora.`)) return;
      if(!tentativa) tentativa = { chave: pdxNovoId(), assinatura };
      pdvPrazoSalvarTentativa(tentativa); // preservar a chave ANTES de enviar, inclusive em falha de rede
    }
  } catch(e){ pdvMensagem('Não foi possível preservar a tentativa de Nota a Prazo nesta sessão. Não finalize; confira o armazenamento do navegador.'); return; }

  const btn = $('btn-finalizar-venda');
  pdvFinalizando = true;
  btn.disabled = true;
  btn.textContent = 'Registrando venda...';
  try {
  // À vista mantém registrar_venda_mista. Prazo usa uma RPC sem pagamentos recebidos.
  const { data, error } = notaPrazo
    ? await supabase.rpc('registrar_venda_prazo', {
      p_cliente_id: clienteId, p_itens: itensParaEnviar, p_cpf_nota: cpfNota,
      p_chave_idempotencia: tentativa.chave
    })
    : await supabase.rpc('registrar_venda_mista', {
    p_cliente_id: clienteId,
    p_itens: itensParaEnviar,
    p_pagamentos: pagamentosParaEnviar,
    p_cpf_nota: cpfNota
  });

  if(error){
    // Uma primeira chamada rejeitada pelo PostgreSQL não confirmou a venda. Uma tentativa
    // anterior com resposta desconhecida mantém a chave até recuperar a mesma venda.
    if(notaPrazo && error.code && !prazoJaPendente) pdvPrazoSalvarTentativa(null);
    if(error.code === 'CX001'){     // Controle de caixa: caixa fechado entre o último passo e a finalização
      pdvMensagem(escapeHtml(error.message));
      cxPdvAtualizar();
      return;
    }
    pdvMensagem('Erro ao registrar venda: ' + escapeHtml(error.message));
    return;
  }

  const linha = data && data[0];
  const vendaId = linha ? linha.venda_id : null;
  const numeroVenda = linha ? linha.numero_venda : null;

  if(!vendaId || !numeroVenda) throw new Error('Resposta da venda não confirmada.');
  await abrirModalVendaConcluida(vendaId, numeroVenda);
  if(notaPrazo) pdvPrazoSalvarTentativa(null);
  pdvMensagem(`Venda nº ${numeroVenda} registrada com sucesso!${notaPrazo ? ' Nota a Prazo: título em aberto no Contas a Receber; nenhum valor recebido.' : ''}`, 'success');

  pdvCarrinho = [];
  pdvPagamentos = [];
  pdvNotaPrazo = false;
  pdvCache.clear(); // o estoque mudou: as próximas leituras consultam o saldo atualizado
  $('pdv-desconto').value = '0';
  $('pdv-cpf-nota').value = '';
  pdxValidarCpfNota();
  pdxResetPreview();
  renderCarrinho();
  $('pdv-busca-produto').focus();

  } catch(e){
    pdvMensagem('Não foi possível confirmar a resposta da venda. Se foi Nota a Prazo, repita com os mesmos dados para recuperar o resultado sem duplicar. Confira o histórico antes de iniciar outra venda.');
  } finally {
    pdvFinalizando = false;
    btn.textContent = 'FINALIZAR VENDA (F3)';
    atualizarPainelPagamentoPdv();
  }
});

// ---------- PDV em tela cheia: atalhos de venda rápida, modal de quantidade, cliente, teclas ----------
// Toda a lógica de venda (busca por GTIN, cupom, estoque, registrar_venda, fiscal pós-venda) continua nas
// funções acima; este bloco só adiciona a interface e o fluxo operacional novo.
//
// ATALHOS (grupos de venda rápida): pertencem à EMPRESA e ficam no Supabase (Migration 005: tabelas pdv_atalhos /
// pdv_atalhos_produtos, sem user_id). Todo acesso passa por pdxAtalhosCarregar()/pdxAtalhosSalvar():
//   - qualquer usuário com PDV lê os atalhos da própria empresa (RPC pdv_atalhos_listar);
//   - só o PROPRIETÁRIO grava (RPC pdv_atalhos_salvar, validada no servidor).
// Nenhum armazenamento do navegador é usado para os atalhos (nem como cache): a fonte é sempre o banco.
// Guarda-se apenas o ID do produto; nome, preço e estoque vêm SEMPRE do cadastro de produtos.
const PDX_POR_PAGINA = 10;
const PDX_MAX_ATALHOS = 30;
const PDX_MAX_PRODUTOS = 100;
const PDX_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

let pdxAtalhos = [];            // [{ id, nome, imagem, produtos: [{ produto_id, imagem }] }]
let pdxAtalhosErro = null;       // 'MIGRATION' (banco sem a 005) | 'ERRO' | null
let pdxSalvando = false, pdxSujo = false;
const pdxPodeConfigurar = () => !!acesso && acesso.papel === 'proprietario';
function pdxNovoId(){
  if(window.crypto && crypto.randomUUID) return crypto.randomUUID();
  const b = crypto.getRandomValues(new Uint8Array(16)); b[6] = (b[6] & 15) | 64; b[8] = (b[8] & 63) | 128;
  const x = Array.from(b, v => v.toString(16).padStart(2, '0')).join('');
  return `${x.slice(0,8)}-${x.slice(8,12)}-${x.slice(12,16)}-${x.slice(16,20)}-${x.slice(20)}`;
}
const pdxProdMap = new Map();   // id -> produto (colunas PDV_COLUNAS), cache de tela
let pdxAtalhoAberto = null;
let pdxProdutosAtalho = [];
let pdxPagina = 0;
let pdxAtalhoSeq = 0;
let pdxProdAtual = null;
let pdxCfgSel = null;
let pdxRelogioTimer = null;

const PDX_PLACEHOLDER = '<svg class="pdx-ph" viewBox="0 0 24 24"><rect x="3.5" y="4.5" width="17" height="15" rx="2"/><circle cx="9" cy="10" r="1.6"/><path d="M4 17l5-4.5 3.5 3 3-2.5L20 16"/></svg>';

// Imagem: só aceita data:image (base64) ou caminho relativo do próprio sistema. Nunca URL externa.
function pdxSrcSegura(s){
  if(typeof s !== 'string' || !s) return '';
  if(/^data:image\/(png|jpe?g|webp|svg\+xml);base64,[A-Za-z0-9+/=]+$/.test(s)) return s;
  if(/^(?!\/\/)(\/|\.\/|[\w-]+\/)[\w\-./]*\.(png|jpe?g|webp|svg)$/i.test(s)) return s;
  return '';
}
function pdxImgHtml(src){
  const s = pdxSrcSegura(src);
  return s ? `<img src="${escapeHtml(s)}" alt="" loading="lazy">` : PDX_PLACEHOLDER;
}

// ----- armazenamento: Supabase, por empresa -----
function pdxSanear(bruto){
  const lista = Array.isArray(bruto && bruto.atalhos) ? bruto.atalhos : [];
  const usados = new Set();
  return lista.slice(0, PDX_MAX_ATALHOS).map(a => {
    const nome = String((a && a.nome) || '').trim().slice(0, 40);
    if(!nome) return null;
    let id = String((a && a.id) || '');
    if(!PDX_UUID.test(id) || usados.has(id)) id = pdxNovoId();
    usados.add(id);
    const vistos = new Set();
    const produtos = (Array.isArray(a.produtos) ? a.produtos : []).filter(p => {
      if(!p || !PDX_UUID.test(String(p.produto_id || '')) || vistos.has(p.produto_id)) return false;
      vistos.add(p.produto_id);
      return true;
    }).slice(0, PDX_MAX_PRODUTOS).map(p => ({ produto_id: p.produto_id, imagem: pdxSrcSegura(p.imagem) || null }));
    return { id, nome, imagem: pdxSrcSegura(a.imagem) || null, produtos };
  }).filter(Boolean);
}

function pdxRpcInexistente(err){
  const m = String((err && (err.message || '')) || '');
  return !!err && (err.code === 'PGRST202' || err.code === '42883' || /could not find the function|does not exist/i.test(m));
}

async function pdxAtalhosCarregar(){
  pdxAtalhosErro = null;
  try {
    const { data, error } = await supabase.rpc('pdv_atalhos_listar');
    if(error) throw error;
    pdxAtalhos = pdxSanear({ atalhos: data });
  } catch(err){
    console.error(err);
    pdxAtalhos = [];
    pdxAtalhosErro = pdxRpcInexistente(err) ? 'MIGRATION' : 'ERRO';
  }
}

function pdxStatusSalvar(txt, erro){
  const el = $('pdx-cfg-status');
  if(el){ el.textContent = txt || ''; el.className = 'pdx-cfg-status' + (erro ? ' erro' : ''); }
}

// Grava o conjunto de atalhos da empresa (só o proprietário; o servidor confere de novo).
// Várias alterações seguidas viram poucas gravações: sempre vai o estado mais recente.
async function pdxAtalhosSalvar(){
  if(!pdxPodeConfigurar()) return false;
  pdxSujo = true;
  if(pdxSalvando) return true;
  pdxSalvando = true;
  let ok = true;
  try {
    while(pdxSujo){
      pdxSujo = false;
      pdxStatusSalvar('Salvando...');
      const payload = pdxAtalhos.map(a => ({
        id: a.id, nome: a.nome, imagem: a.imagem || null,
        produtos: a.produtos.map(p => ({ produto_id: p.produto_id, imagem: p.imagem || null }))
      }));
      const { error } = await supabase.rpc('pdv_atalhos_salvar', { p_atalhos: payload });
      if(error){
        console.error(error);
        ok = false;
        pdxSujo = false;
        pdxStatusSalvar(pdxRpcInexistente(error)
          ? 'Não foi possível salvar: o banco ainda não recebeu a Migration 005 (atalhos da empresa).'
          : 'Não foi possível salvar os atalhos na empresa: ' + (error.message || 'erro desconhecido'), true);
      }
    }
    if(ok) pdxStatusSalvar('Salvo para toda a empresa.');
  } finally { pdxSalvando = false; }
  return ok;
}

// ----- produtos dos atalhos (sempre do cadastro) -----
async function pdxGarantirProdutos(ids){
  const faltam = ids.filter(id => !pdxProdMap.has(id));
  for(let i = 0; i < faltam.length; i += 50){
    const data = await pdvConsultarProdutos({ ids: faltam.slice(i, i + 50) });
    data.forEach(p => pdxProdMap.set(p.id, p));
  }
}
async function pdxAtualizarProdutos(ids){
  // estoque/preço sempre frescos ao abrir um atalho
  ids.forEach(id => pdxProdMap.delete(id));
  await pdxGarantirProdutos(ids);
}

// ----- cabeçalho -----
function pdxRelogio(){
  if($('view-pdv').classList.contains('hidden')){
    clearInterval(pdxRelogioTimer); pdxRelogioTimer = null; return;
  }
  const d = new Date();
  $('pdx-relogio').textContent = d.toLocaleDateString('pt-BR') + ' ' + d.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' });
}

function pdxIniciar(){
  $('pdx-empresa').textContent = $('topbar-empresa').textContent || '—';
  $('pdx-operador').textContent = window.__pdxOperador || $('topbar-email').textContent || '—';
  $('btn-sair-pdv').textContent = primeiroModuloPermitido('pdv') ? '← Sair do PDV' : 'Sair do sistema';
  pdxRelogio();
  clearInterval(pdxRelogioTimer);
  pdxRelogioTimer = setInterval(pdxRelogio, 15000);
  atualizarPainelPagamentoPdv();
  $('btn-pdx-config-atalhos').classList.toggle('hidden', !pdxPodeConfigurar());   // funcionário só usa os atalhos
  pdxAtalhosCarregar().then(pdxRenderAtalhos);
  cxPdvAtualizar();                                                                // Controle de caixa: faixa/estado do Caixa PDV
}

// ----- linha compacta de atalhos -----
function pdxRenderAtalhos(){
  const box = $('pdx-atalhos-lista');
  if(pdxAtalhos.length === 0){
    let msg;
    if(pdxAtalhosErro === 'MIGRATION') msg = 'Atalhos da empresa indisponíveis: o banco ainda não recebeu a Migration 005.';
    else if(pdxAtalhosErro) msg = 'Não foi possível carregar os atalhos da empresa. Feche e abra o PDV para tentar de novo.';
    else if(pdxPodeConfigurar()) msg = 'Nenhum atalho criado. Use “Configurar” para criar atalhos de venda rápida.';
    else msg = 'Nenhum atalho configurado pelo proprietário da empresa.';
    box.innerHTML = `<span class="pdx-atalhos-vazio">${escapeHtml(msg)}</span>`;
    return;
  }
  box.innerHTML = '';
  pdxAtalhos.forEach(a => {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'pdx-atalho';
    b.innerHTML = `<span class="pdx-atalho-img">${pdxImgHtml(a.imagem)}</span><span>${escapeHtml(a.nome)}</span>`;
    b.addEventListener('click', () => pdxAbrirAtalho(a.id));
    box.appendChild(b);
  });
}

// ----- tela do atalho (até 10 por página) -----
async function pdxAbrirAtalho(id){
  const a = pdxAtalhos.find(x => x.id === id);
  if(!a) return;
  pdvMensagem('');
  pdxAtalhoAberto = a;
  pdxPagina = 0;
  pdxProdutosAtalho = [];
  $('pdx-atalho-titulo').textContent = a.nome;
  $('pdx-atalho-grid').innerHTML = '<div class="pdx-vazio">Carregando produtos...</div>';
  $('pdx-atalho-pag').classList.add('hidden');
  $('pdx-modal-atalho').classList.remove('hidden');
  const seq = ++pdxAtalhoSeq;
  try {
    const ids = a.produtos.map(p => p.produto_id);
    if(ids.length) await pdxAtualizarProdutos(ids);
    if(seq !== pdxAtalhoSeq) return;
    pdxProdutosAtalho = a.produtos.map(p => ({ ref: p, produto: pdxProdMap.get(p.produto_id) })).filter(x => x.produto);
  } catch(err){
    console.error(err);
    if(seq !== pdxAtalhoSeq) return;
    $('pdx-atalho-grid').innerHTML = '<div class="pdx-vazio">Não foi possível carregar os produtos deste atalho.</div>';
    return;
  }
  pdxRenderAtalhoGrid();
}

function pdxRenderAtalhoGrid(){
  const grid = $('pdx-atalho-grid');
  const total = pdxProdutosAtalho.length;
  if(total === 0){
    grid.innerHTML = '<div class="pdx-vazio">Nenhum produto neste atalho ainda.<br>Use “Configurar” na tela do PDV para escolher os produtos.</div>';
    $('pdx-atalho-pag').classList.add('hidden');
    return;
  }
  const paginas = Math.ceil(total / PDX_POR_PAGINA);
  if(pdxPagina >= paginas) pdxPagina = paginas - 1;
  if(pdxPagina < 0) pdxPagina = 0;

  grid.innerHTML = '';
  pdxProdutosAtalho.slice(pdxPagina * PDX_POR_PAGINA, (pdxPagina + 1) * PDX_POR_PAGINA).forEach(({ ref, produto }) => {
    const semEstoque = Number(produto.quantidade_estoque ?? 0) <= 0;
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'pdx-prod';
    b.disabled = semEstoque && !pdvPermitirSemEstoque;
    b.innerHTML = `
      <span class="pdx-img-slot">${pdxImgHtml(ref.imagem)}</span>
      <span class="pdx-prod-nome">${escapeHtml(produto.nome)}</span>
      <span class="pdx-prod-preco">${formatarReais(produto.preco_venda)}</span>
      ${semEstoque ? `<span class="pdx-prod-sem">${pdvPermitirSemEstoque ? 'Sem saldo (venda liberada)' : 'Sem estoque'}</span>` : ''}`;
    b.addEventListener('click', () => pdxAbrirAdicionar(produto, ref.imagem));
    grid.appendChild(b);
  });

  const pag = $('pdx-atalho-pag');
  pag.classList.toggle('hidden', paginas <= 1);
  $('pdx-atalho-pag-txt').textContent = `${pdxPagina + 1} / ${paginas}`;
  $('btn-pdx-pag-ant').disabled = pdxPagina === 0;
  $('btn-pdx-pag-prox').disabled = pdxPagina >= paginas - 1;
}

$('btn-pdx-pag-ant').addEventListener('click', () => { pdxPagina--; pdxRenderAtalhoGrid(); });
$('btn-pdx-pag-prox').addEventListener('click', () => { pdxPagina++; pdxRenderAtalhoGrid(); });
$('btn-pdx-atalho-fechar').addEventListener('click', () => { pdxFecharTudo(); focarCampoPdv(); });

function pdxFecharTudo(){
  ['pdx-modal-add', 'pdx-modal-atalho'].forEach(id => $(id).classList.add('hidden'));
  pdxAtalhoAberto = null;
  pdxProdAtual = null;
  pdxAtalhoSeq++;
}

// ----- modal: adicionar ao cupom -----
function pdxLerNumero(txt){
  let t = String(txt ?? '').trim().replace(/\s/g, '');
  if(t.includes(',')) t = t.replace(/\./g, '').replace(',', '.');
  const n = parseFloat(t);
  if(!isFinite(n)) return 0;
  return Math.min(999999, Math.round(n * 1000) / 1000);
}

function pdxAbrirAdicionar(produto, imagem, inicial){
  pdxProdAtual = produto;
  const granel = pdvEhGranel(produto);
  $('pdx-add-img').innerHTML = `<span class="pdx-img-slot">${pdxImgHtml(imagem)}</span>`;
  $('pdx-add-nome').textContent = produto.nome;
  $('pdx-add-preco').textContent = pdvRotuloPreco(produto);
  $('pdx-add-estoque').textContent = `Estoque disponível: ${formatarQuantidade(produto.quantidade_estoque)}${produto.unidade_comercial ? ' ' + produto.unidade_comercial : ''}`;
  $('pdx-add-erro').textContent = '';
  document.querySelector('#pdx-modal-add .pdx-card-head h3').textContent = granel ? 'Informar quantidade / peso' : 'Adicionar ao cupom';
  document.querySelector('#pdx-modal-add label.pdx-rotulo').textContent = granel && produto.unidade_comercial ? `Quantidade (${produto.unidade_comercial})` : 'Quantidade';
  const inp = $('pdx-add-qtd');
  // a granel começa vazio (o operador digita o peso); se já havia uma quantidade digitada no PDV (≠ 1), vem preenchida
  inp.value = granel ? (inicial > 0 && inicial !== 1 ? String(inicial).replace('.', ',') : '') : '1,000';
  inp.placeholder = granel ? '0,000' : '';
  pdxAtualizarTotalGranel();
  $('pdx-modal-add').classList.remove('hidden');
  setTimeout(() => { inp.focus(); inp.select(); }, 0);
}

// Total do item a granel: round(quantidade × preço, 2) em inteiros — o mesmo cálculo do banco (itens_venda.subtotal).
function pdxAtualizarTotalGranel(){
  const el = $('pdx-add-total');
  const p = pdxProdAtual;
  if(!p || !pdvEhGranel(p)){ el.classList.add('hidden'); el.textContent = ''; return; }
  const q = pdxLerNumero($('pdx-add-qtd').value);
  const centavos = Math.floor((Math.round(q * 10000) * Math.round(Number(p.preco_venda) * 100) + 5000) / 10000);
  el.textContent = 'Total: ' + formatarReais(centavos / 100);
  el.classList.remove('hidden');
}
$('pdx-add-qtd').addEventListener('input', pdxAtualizarTotalGranel);

function pdxConfirmarAdicionar(){
  const p = pdxProdAtual;
  if(!p) return;
  const q = pdxLerNumero($('pdx-add-qtd').value);
  if(!(q > 0)){
    $('pdx-add-erro').textContent = 'Informe uma quantidade maior que zero.';
    $('pdx-add-qtd').focus(); $('pdx-add-qtd').select();
    return;
  }
  // mesma regra do PDV: valida estoque (mensagem clara dentro do modal), soma na linha existente, atualiza cupom e totais
  const v = pdvValidarEstoque(p, q);
  if(!v.ok){
    $('pdx-add-erro').textContent = v.msg;
    beepPdv();
    $('pdx-add-qtd').focus(); $('pdx-add-qtd').select();
    return;
  }
  if(adicionarProdutoAoCarrinho(p, q)){
    mostrarUltimoLidoPdv(p);
    limparCampoPdv();
  }
  pdxFecharTudo();          // fecha o modal e a tela do atalho → volta à tela principal
  focarCampoPdv();          // foco imediato no CÓDIGO DE BARRAS
}

$('btn-pdx-add-ok').addEventListener('click', pdxConfirmarAdicionar);
$('btn-pdx-add-cancelar').addEventListener('click', () => {
  $('pdx-modal-add').classList.add('hidden');
  pdxProdAtual = null;
  focarCampoPdv();
});
$('pdx-add-qtd').addEventListener('keydown', (e) => {
  if(e.key === 'Enter'){ e.preventDefault(); pdxConfirmarAdicionar(); }
});

// ----- pagamento -----
// Os botões de forma de pagamento (#pdx-pagto) agora ADICIONAM um pagamento à venda (pagamento
// misto/parcial, Migration 028): handlers e estado em pdvAdicionarPagamento/atualizarPainelPagamentoPdv,
// logo depois de atualizarTotalPdv. A antiga seleção de uma forma única (#pdv-pagamento) não existe mais.

// ----- CPF/CNPJ na nota (campo opcional no rodapé do PDV) -----
$('pdv-cpf-nota').addEventListener('input', pdxValidarCpfNota);
$('pdv-cpf-nota').addEventListener('blur', pdxValidarCpfNota);

// ----- cliente (a seleção continua no <select id="pdv-cliente">, usado pela venda) -----
function pdxAtualizarClienteRotulo(){
  const sel = $('pdv-cliente');
  const opt = sel.options[sel.selectedIndex];
  $('pdx-cliente-nome').textContent = sel.value && opt ? opt.textContent : 'Consumidor Final';
}

function pdxRenderClientes(){
  const termo = $('pdx-cliente-busca').value.trim().toLowerCase();
  const lista = $('pdx-cliente-lista');
  lista.innerHTML = '';
  const atual = $('pdv-cliente').value;
  Array.from($('pdv-cliente').options).forEach(o => {
    const documentoBusca = normalizarDocumentoNota(termo);
    if(termo && o.value && !o.textContent.toLowerCase().includes(termo) && !(/^\d+$/.test(documentoBusca) && (pdvClientesCpf.get(o.value) || '').includes(documentoBusca))) return;
    if(termo && !o.value) return; // “Consumidor Final” só aparece sem filtro
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'pdx-cliente-item' + (o.value === atual ? ' sel' : '');
    b.textContent = o.value ? o.textContent : 'Consumidor Final';
    b.addEventListener('click', () => {
      $('pdv-cliente').value = o.value;
      pdxAtualizarClienteRotulo();
      atualizarPainelPagamentoPdv();
      // Cliente com CPF ou CNPJ válido no cadastro: preenche o documento na nota automaticamente.
      // O operador ainda pode alterar ou apagar o campo antes de finalizar a venda.
      const cpfDoCliente = o.value ? pdvClientesCpf.get(o.value) : null;
      if(cpfDoCliente && documentoNotaValido(cpfDoCliente)){
        $('pdv-cpf-nota').value = cpfDoCliente;
        pdxValidarCpfNota();
      }
      $('pdx-modal-cliente').classList.add('hidden');
      focarCampoPdv();
    });
    lista.appendChild(b);
  });
  if(!lista.children.length) lista.innerHTML = '<div class="pdx-vazio" style="padding:20px;">Nenhum cliente encontrado.</div>';
}

function pdxAbrirCliente(){
  $('pdx-cliente-busca').value = '';
  pdxRenderClientes();
  $('pdx-modal-cliente').classList.remove('hidden');
  setTimeout(() => $('pdx-cliente-busca').focus(), 0);
}
$('btn-pdx-cliente').addEventListener('click', pdxAbrirCliente);
$('btn-pdx-cliente-fechar').addEventListener('click', () => { $('pdx-modal-cliente').classList.add('hidden'); focarCampoPdv(); });
$('pdx-cliente-busca').addEventListener('input', pdxRenderClientes);
$('pdx-cliente-busca').addEventListener('keydown', (e) => {
  if(e.key === 'Enter'){
    e.preventDefault();
    const primeiro = $('pdx-cliente-lista').querySelector('.pdx-cliente-item');
    if(primeiro) primeiro.click();
  }
});

// ----- botões da coluna esquerda / cabeçalho -----
$('btn-pdx-cancelar').addEventListener('click', () => {
  $('pdv-qtd').value = 1;
  limparCampoPdv();
  pdxResetPreview();
  pdvMensagem('');
  $('pdv-busca-produto').focus();
});
$('btn-pdx-limpar').addEventListener('click', () => {
  $('pdv-qtd').value = 1;
  limparCampoPdv();
  $('pdv-busca-produto').focus();
});
$('btn-sair-pdv').addEventListener('click', () => {
  // o cupom em andamento fica guardado; quem só tem PDV sai do sistema
  const destino = primeiroModuloPermitido('pdv');
  if(destino) abrirView(destino); else $('btn-logout').click();
});
$('pdv-desconto').addEventListener('keydown', (e) => {
  if(e.key === 'Enter'){ e.preventDefault(); $('pdv-busca-produto').focus(); }
});

function pdxResetPreview(){
  pdvProdutoAtivo = null;
  $('pdv-preview-nome').textContent = '—';
  $('pdv-preview-sub').textContent = 'Bipe um produto ou pesquise pelo nome.';
  $('pdv-preview-preco').textContent = '—';
}

// ----- teclas de atalho e ESC (respeitam o que já existe: só agem com o PDV aberto) -----
function pdxAberto(id){ return !$(id).classList.contains('hidden'); }

document.addEventListener('keydown', (e) => {
  if($('view-pdv').classList.contains('hidden')) return;
  // o modal fiscal pós-venda (e o importador) têm prioridade total
  if(document.querySelector('#dialog-cupom-pos-venda[open], .modal-overlay:not(.hidden), .imp-overlay')) return;

  if(e.key === 'Escape'){
    if(pdxAberto('pdx-modal-dinheiro')){ e.preventDefault(); pdvCancelarDinheiro(); return; }
    if(pdxAberto('pdx-modal-config')){ pdxCfgFechar(); }
    else if(pdxAberto('pdx-modal-cliente')){ $('pdx-modal-cliente').classList.add('hidden'); }
    else if(pdxAberto('pdx-modal-add')){ $('pdx-modal-add').classList.add('hidden'); pdxProdAtual = null; }
    else if(pdxAberto('pdx-modal-atalho')){ pdxFecharTudo(); }
    else return;
    e.preventDefault();
    if(!pdxAberto('pdx-modal-atalho')) focarCampoPdv();
    return;
  }

  if(document.querySelector('.pdx-modal:not(.hidden)')) return; // teclas F só na tela principal

  if(e.key === 'F2'){ e.preventDefault(); pdxAbrirCliente(); }
  else if(e.key === 'F3'){
    e.preventDefault();
    const b = $('btn-finalizar-venda');
    if(!b.disabled) b.click();
  }
  else if(e.key === 'F5'){
    e.preventDefault();
    const d = $('pdv-desconto');
    if(!d.disabled){ d.focus(); d.select(); }
  }
});

// F9 = abre a janela "Pesquisa de produtos" (modal no centro do PDV). Ouvinte próprio na fase de captura da janela: roda antes
// de qualquer outro tratamento de teclado e reconhece a tecla por key, code ou keyCode. Mesmas travas das demais teclas F
// (só com o PDV aberto e sem painel/modal por cima). O campo CÓDIGO DE BARRAS e a lista dele não são tocados.
window.addEventListener('keydown', (e) => {
  if(!(e.key === 'F9' || e.code === 'F9' || e.keyCode === 120)) return;
  if(e.ctrlKey || e.altKey || e.metaKey) return;
  if($('view-pdv').classList.contains('hidden')) return;
  if(document.querySelector('#dialog-cupom-pos-venda[open], .modal-overlay:not(.hidden), .imp-overlay, .pdx-modal:not(.hidden)')) return;
  e.preventDefault();
  pdxPesqAbrir();
}, true);

// ----- janela "Pesquisa de produtos" (F9) -----
// Reaproveita a busca paginada (pdvBuscarPagina → RPC pdv_produtos_buscar, Migration 039), o desenho do item da lista
// (pdvCriarItemResultado) e a adição ao cupom (pdvAdicionarOuPedirGranel). Estado próprio: não mexe na lista do campo de barras.
let pesqItens = [];            // produtos já carregados (as páginas são acrescentadas ao fim)
let pesqIdx = -1;              // item selecionado
let pesqTermo = '';            // termo a que a lista se refere
let pesqTotal = 0, pesqOffset = 0;
let pesqTemMais = false, pesqLimitada = false, pesqErroMais = false;
let pesqBuscando = false;      // primeira página em andamento
let pesqCarregandoRef = null, pesqPromessa = null;
let pesqSeq = 0;               // invalida respostas de buscas antigas
let pesqRenderRef = null, pesqRenderQtd = 0;
let pesqTimer = null;

const pesqAberta = () => !$('pdx-modal-pesq').classList.contains('hidden');

function pdxPesqAbrir(){
  pesqSeq++;
  pesqItens = []; pesqIdx = -1; pesqTermo = ''; pesqTotal = 0; pesqOffset = 0;
  pesqTemMais = false; pesqLimitada = false; pesqErroMais = false; pesqBuscando = false; pesqCarregandoRef = null; pesqPromessa = null;
  pesqRenderRef = null; pesqRenderQtd = 0;
  clearTimeout(pesqTimer);
  $('pdx-pesq-busca').value = '';
  pdxPesqRender();
  $('pdx-modal-pesq').classList.remove('hidden');
  setTimeout(() => $('pdx-pesq-busca').focus(), 0);
}

function pdxPesqFechar(){
  if(!pesqAberta()) return;
  pesqSeq++;                       // respostas que ainda cheguem são descartadas
  clearTimeout(pesqTimer);
  $('pdx-modal-pesq').classList.add('hidden');
  focarCampoPdv();
}

function pesqTextoRodape(){
  const n = pesqItens.length;
  if(pesqErroMais) return 'Não foi possível carregar mais produtos. Role a lista para tentar de novo.';
  if(pesqCarregandoRef === pesqItens) return `Carregando… (${n} de ${pesqTotal})`;
  if(pesqTemMais) return `${n} de ${pesqTotal} produtos — role para carregar mais`;
  if(pesqLimitada) return `Primeiros ${n} produtos — digite mais letras para refinar`;
  return `${n} produto${n === 1 ? '' : 's'}`;
}

function pdxPesqRender(){
  const lista = $('pdx-pesq-lista');
  const itens = pesqItens;
  if(itens.length === 0){
    const termo = $('pdx-pesq-busca').value.trim();
    let msg = 'Digite o nome, o código interno ou o código de barras do produto.';
    if(termo) msg = pesqBuscando || pesqTermo !== termo ? 'Buscando…' : `Nenhum produto encontrado para “${termo}”.`;
    lista.innerHTML = `<div class="pdx-pesq-vazio">${escapeHtml(msg)}</div>`;
    pesqRenderRef = null; pesqRenderQtd = 0;
    return;
  }

  // Lista nova → desenha do zero. Mesma lista com itens a mais (próxima página) → só acrescenta os novos.
  let rodape = lista.querySelector('.pdx-pesq-rodape');
  if(pesqRenderRef !== itens || !rodape){
    lista.innerHTML = '';
    rodape = document.createElement('div');
    rodape.className = 'pdx-pesq-rodape';
    lista.appendChild(rodape);
    pesqRenderRef = itens; pesqRenderQtd = 0;
    lista.scrollTop = 0;
  }
  if(pesqRenderQtd < itens.length){
    const frag = document.createDocumentFragment();
    for(; pesqRenderQtd < itens.length; pesqRenderQtd++) frag.appendChild(pdvCriarItemResultado(itens[pesqRenderQtd], pesqRenderQtd));
    lista.insertBefore(frag, rodape);
  }
  const atual = lista.querySelector('.search-result-item.active');
  const novo = pesqIdx >= 0 ? lista.children[pesqIdx] : null;
  const novoItem = novo && novo.classList.contains('search-result-item') ? novo : null;
  if(atual && atual !== novoItem) atual.classList.remove('active');
  if(novoItem) novoItem.classList.add('active');
  rodape.textContent = pesqTextoRodape();

  // se a página não encheu a caixa (sem barra de rolagem), já busca a próxima
  if(pesqTemMais && !pesqErroMais && pesqCarregandoRef !== itens){
    requestAnimationFrame(() => {
      if(itens === pesqItens && pesqAberta() && lista.clientHeight > 0 && lista.scrollHeight <= lista.clientHeight + 2) pdxPesqCarregarMais();
    });
  }
}

function pesqRolarParaAtivo(){
  const c = $('pdx-pesq-lista');
  const el = pesqIdx >= 0 ? c.children[pesqIdx] : null;
  if(!el || !el.classList.contains('search-result-item')) return;
  const rodape = c.querySelector('.pdx-pesq-rodape');
  const hRodape = rodape ? rodape.offsetHeight : 0;
  if(el.offsetTop < c.scrollTop) c.scrollTop = el.offsetTop;
  else if(el.offsetTop + el.offsetHeight > c.scrollTop + c.clientHeight - hRodape) c.scrollTop = el.offsetTop + el.offsetHeight - c.clientHeight + hRodape;
}

// Primeira página de um termo (as seguintes vêm por pdxPesqCarregarMais).
async function pdxPesqBuscar(termo){
  const seq = ++pesqSeq;
  pesqBuscando = true;
  if(pesqItens.length === 0) pdxPesqRender();
  try {
    const res = await pdvBuscarPagina(termo, 0);
    if(seq !== pesqSeq) return null;
    pesqTermo = termo;
    pesqItens = res.itens;
    pesqTotal = res.total;
    pesqOffset = res.itens.length;
    pesqLimitada = !!res.limitada;
    pesqErroMais = false;
    pesqTemMais = !res.limitada && res.itens.length > 0 && res.itens.length < res.total;
    pesqIdx = res.itens.length ? 0 : -1;
    pesqBuscando = false;
    pdxPesqRender();
    return res;
  } catch(err){
    console.error(err);
    if(seq === pesqSeq){
      pesqBuscando = false;
      pesqItens = []; pesqIdx = -1; pesqTermo = termo;
      $('pdx-pesq-lista').innerHTML = '<div class="pdx-pesq-vazio">Não foi possível pesquisar agora. Tente de novo.</div>';
      pesqRenderRef = null; pesqRenderQtd = 0;
    }
    return null;
  }
}

function pdxPesqCarregarMais(){
  const ref = pesqItens;
  if(pesqCarregandoRef === ref && pesqPromessa) return pesqPromessa;
  if(!pesqTemMais || ref.length === 0) return Promise.resolve(false);
  const seq = pesqSeq, termo = pesqTermo;
  pesqCarregandoRef = ref;
  pesqErroMais = false;
  pdxPesqRender();
  const p = (async () => {
    try {
      const res = await pdvBuscarPagina(termo, pesqOffset);
      if(seq !== pesqSeq || ref !== pesqItens) return false;
      const vistos = new Set(ref.map(x => x.id));
      res.itens.forEach(x => { if(!vistos.has(x.id)) ref.push(x); });
      pesqOffset += res.itens.length;
      if(res.total) pesqTotal = res.total;
      pesqTemMais = res.itens.length > 0 && pesqOffset < pesqTotal;
      return true;
    } catch(err){
      console.error(err);
      if(seq === pesqSeq && ref === pesqItens) pesqErroMais = true;
      return false;
    } finally {
      if(pesqCarregandoRef === ref){ pesqCarregandoRef = null; pesqPromessa = null; }
      if(ref === pesqItens && pesqAberta()) pdxPesqRender();
    }
  })();
  pesqPromessa = p;
  return p;
}

// Escolheu um produto (mouse ou Enter): fecha a janela e adiciona ao cupom pela função existente (a granel pede o peso).
function pdxPesqSelecionar(produto){
  if(!produto) return;
  pesqSeq++;
  clearTimeout(pesqTimer);
  $('pdx-modal-pesq').classList.add('hidden');
  const qtd = lerQtdPdv();
  const ok = pdvAdicionarOuPedirGranel(produto, qtd);
  $('pdv-qtd').value = 1;
  if(ok){
    mostrarUltimoLidoPdv(produto);
    limparCampoPdv();
  }
  focarCampoPdv();
}

function pesqMover(novo){
  if(novo < 0 || novo >= pesqItens.length) return;
  pesqIdx = novo;
  pdxPesqRender();
  pesqRolarParaAtivo();
  if(pesqTemMais && pesqItens.length - novo <= 5) pdxPesqCarregarMais();   // adianta a próxima página
}

async function pesqEnter(){
  const termo = $('pdx-pesq-busca').value.trim();
  if(!termo) return;
  if(pesqTermo !== termo || pesqBuscando){
    // Enter antes da lista chegar: busca agora; só adiciona sozinho se houver UM único produto
    clearTimeout(pesqTimer);
    const res = await pdxPesqBuscar(termo);
    if(res && res.itens.length === 1 && pesqAberta()) pdxPesqSelecionar(res.itens[0]);
    return;
  }
  const alvo = pesqItens[pesqIdx] || pesqItens[0];
  if(alvo) pdxPesqSelecionar(alvo);
}

$('pdx-pesq-busca').addEventListener('input', (e) => {
  const termo = e.target.value.trim();
  clearTimeout(pesqTimer);
  if(!termo){
    pesqSeq++;                     // descarta busca em andamento
    pesqItens = []; pesqIdx = -1; pesqTermo = ''; pesqTotal = 0; pesqOffset = 0; pesqTemMais = false; pesqLimitada = false; pesqErroMais = false; pesqBuscando = false;
    pdxPesqRender();
    return;
  }
  if(pesqItens.length === 0) pdxPesqRender();   // mostra "Buscando…"
  pesqTimer = setTimeout(() => pdxPesqBuscar(termo), 180);
});

// Teclado da janela (fase de captura: vale com o foco em qualquer ponto da janela e impede os atalhos gerais do PDV):
// ESC fecha sem adicionar; setas/PageUp/PageDown navegam; Enter escolhe; F2/F3/F5/F9 ficam sem efeito enquanto ela está aberta.
window.addEventListener('keydown', (e) => {
  if(!pesqAberta()) return;
  const k = e.key;
  if(k === 'Escape'){ e.preventDefault(); e.stopPropagation(); pdxPesqFechar(); return; }
  if(k === 'F2' || k === 'F3' || k === 'F5' || k === 'F9'){ e.preventDefault(); e.stopPropagation(); return; }
  if(e.target && e.target.tagName === 'BUTTON') return;   // Enter/espaço num botão (X) agem sobre o botão
  if(k === 'ArrowDown' || k === 'ArrowUp' || k === 'PageDown' || k === 'PageUp'){
    e.preventDefault(); e.stopPropagation();
    if(!pesqItens.length) return;
    const passo = (k === 'PageDown' || k === 'PageUp') ? 8 : 1;
    const dir = (k === 'ArrowDown' || k === 'PageDown') ? 1 : -1;
    let novo = (pesqIdx < 0 ? 0 : pesqIdx) + dir * (pesqIdx < 0 ? 0 : passo);
    if(dir > 0 && novo >= pesqItens.length){
      if(pesqTemMais){
        const ref = pesqItens, alvo = pesqIdx + passo;
        pdxPesqCarregarMais().then((ok) => {
          if(ref === pesqItens && pesqAberta()) pesqMover(Math.min(ok ? alvo : pesqItens.length - 1, pesqItens.length - 1));
        });
        return;
      }
      novo = pesqItens.length - 1;
    }
    pesqMover(Math.max(0, novo));
    return;
  }
  if(k === 'Enter'){ e.preventDefault(); e.stopPropagation(); pesqEnter(); }
}, true);

// Mouse: escolher produto, rolar para carregar mais, fechar no X ou clicando fora da janela.
$('pdx-pesq-lista').addEventListener('mousedown', (e) => {
  const el = e.target.closest ? e.target.closest('.search-result-item') : null;
  if(el){
    e.preventDefault();
    pdxPesqSelecionar(pesqItens[Number(el.dataset.idx)]);
  }
});
$('pdx-pesq-lista').addEventListener('scroll', () => {
  const c = $('pdx-pesq-lista');
  if(pesqTemMais && c.scrollTop + c.clientHeight >= c.scrollHeight - 120) pdxPesqCarregarMais();
});
$('btn-pdx-pesq-fechar').addEventListener('click', pdxPesqFechar);
$('pdx-modal-pesq').addEventListener('mousedown', (e) => {
  if(e.target === $('pdx-modal-pesq')){ e.preventDefault(); pdxPesqFechar(); }   // clique no fundo escuro, fora da janela
});
// clicar em áreas sem campo dentro da janela não tira o foco do campo de pesquisa (a barra de rolagem da lista continua normal)
document.querySelector('#pdx-modal-pesq .pdx-card-pesq').addEventListener('mousedown', (e) => {
  if(e.target.closest('input, button') || e.target === $('pdx-pesq-lista')) return;
  e.preventDefault();
});

// ----- configurar atalhos (provisório) -----
function pdxCfgAbrir(){
  pdxCfgSel = pdxAtalhos.length ? (pdxAtalhos.find(a => a.id === pdxCfgSel) || pdxAtalhos[0]).id : null;
  pdxCfgRender();
  $('pdx-modal-config').classList.remove('hidden');
}
function pdxCfgFechar(){
  $('pdx-modal-config').classList.add('hidden');
  pdxRenderAtalhos();
}
$('btn-pdx-config-atalhos').addEventListener('click', pdxCfgAbrir);
$('btn-pdx-cfg-fechar').addEventListener('click', () => { pdxCfgFechar(); focarCampoPdv(); });

function pdxCfgAtual(){ return pdxAtalhos.find(a => a.id === pdxCfgSel) || null; }

function pdxCfgRender(){
  const lista = $('pdx-cfg-atalhos');
  lista.innerHTML = '';
  pdxAtalhos.forEach(a => {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'pdx-cfg-item' + (a.id === pdxCfgSel ? ' sel' : '');
    b.innerHTML = `${escapeHtml(a.nome)} <small>(${a.produtos.length})</small>`;
    b.addEventListener('click', () => { pdxCfgSel = a.id; pdxCfgRender(); });
    lista.appendChild(b);
  });
  if(!pdxAtalhos.length) lista.innerHTML = '<div class="pdx-atalhos-vazio" style="padding:4px 2px;">Nenhum atalho ainda.</div>';
  pdxCfgRenderDetalhe();
}

function pdxCfgRenderDetalhe(){
  const box = $('pdx-cfg-detalhe');
  const a = pdxCfgAtual();
  if(!a){
    box.innerHTML = '<div class="pdx-atalhos-vazio" style="padding:10px;">Crie um atalho (por exemplo, o nome de um grupo de produtos de venda rápida) e depois escolha os produtos dele.</div>';
    return;
  }
  box.innerHTML = `
    <label class="pdx-rotulo" for="pdx-cfg-nome">Nome do atalho</label>
    <input type="text" id="pdx-cfg-nome" class="pdx-input" maxlength="40" value="${escapeHtml(a.nome)}" autocomplete="off">
    <div class="pdx-cfg-img">Imagem do atalho: espaço reservado — será cadastrada depois. Enquanto isso aparece o ícone neutro.</div>
    <h4>Produtos do atalho (<span id="pdx-cfg-qtd">${a.produtos.length}</span>/${PDX_MAX_PRODUTOS}) — aparecem ${PDX_POR_PAGINA} por página</h4>
    <div class="pdx-cfg-lista-prods" id="pdx-cfg-prods"></div>
    <h4>Adicionar produto</h4>
    <input type="text" id="pdx-cfg-busca" class="pdx-input" placeholder="Pesquisar por nome, código ou código de barras..." autocomplete="off">
    <div class="pdx-cfg-res" id="pdx-cfg-res"></div>
    <button type="button" class="pdx-cfg-perigo" id="btn-pdx-cfg-excluir">Excluir este atalho</button>`;

  $('pdx-cfg-nome').addEventListener('change', (e) => {
    const nome = e.target.value.trim().slice(0, 40);
    if(!nome){ e.target.value = a.nome; return; }
    a.nome = nome;
    pdxAtalhosSalvar();
    pdxCfgRender();
  });
  $('btn-pdx-cfg-excluir').addEventListener('click', () => {
    if(!confirm(`Excluir o atalho “${a.nome}”? Os produtos NÃO são apagados, apenas o atalho.`)) return;
    pdxAtalhos = pdxAtalhos.filter(x => x.id !== a.id);
    pdxCfgSel = pdxAtalhos.length ? pdxAtalhos[0].id : null;
    pdxAtalhosSalvar();
    pdxCfgRender();
  });
  const buscar = debounce(async (termo) => {
    const res = $('pdx-cfg-res');
    if(!res) return;
    if(!termo.trim()){ res.innerHTML = ''; return; }
    try {
      const lista = await pesquisarProdutosPdv(termo);
      if($('pdx-cfg-busca').value.trim() !== termo.trim()) return;
      res.innerHTML = '';
      lista.forEach(p => {
        pdxProdMap.set(p.id, p);
        const jaTem = a.produtos.some(x => x.produto_id === p.id);
        const b = document.createElement('button');
        b.type = 'button';
        b.disabled = jaTem;
        b.innerHTML = `<span>${escapeHtml(p.nome)}${jaTem ? ' <em>(já no atalho)</em>' : ''}</span><span>${formatarReais(p.preco_venda)}</span>`;
        b.addEventListener('click', () => {
          if(a.produtos.length >= PDX_MAX_PRODUTOS){ alert('Limite de produtos por atalho atingido.'); return; }
          if(a.produtos.some(x => x.produto_id === p.id)) return;
          a.produtos.push({ produto_id: p.id, imagem: null });
          pdxAtalhosSalvar();
          $('pdx-cfg-busca').value = '';
          res.innerHTML = '';
          pdxCfgRenderProdutos();
          pdxCfgRenderListaSomente();
          $('pdx-cfg-busca').focus();
        });
        res.appendChild(b);
      });
      if(!lista.length) res.innerHTML = '<div class="pdx-atalhos-vazio" style="padding:8px 10px;">Nenhum produto encontrado.</div>';
    } catch(err){ console.error(err); }
  }, 220);
  $('pdx-cfg-busca').addEventListener('input', (e) => buscar(e.target.value));
  pdxCfgRenderProdutos();
}

function pdxCfgRenderListaSomente(){
  // atualiza só os contadores da coluna esquerda sem perder o foco da busca
  const a = pdxCfgAtual();
  if(!a) return;
  const itens = $('pdx-cfg-atalhos').querySelectorAll('.pdx-cfg-item small');
  const idx = pdxAtalhos.indexOf(a);
  if(itens[idx]) itens[idx].textContent = `(${a.produtos.length})`;
}

async function pdxCfgRenderProdutos(){
  const a = pdxCfgAtual();
  const box = $('pdx-cfg-prods');
  if(!a || !box) return;
  $('pdx-cfg-qtd').textContent = a.produtos.length;
  try { await pdxGarantirProdutos(a.produtos.map(p => p.produto_id)); } catch(e){ console.error(e); }
  if(pdxCfgAtual() !== a || !$('pdx-cfg-prods')) return;
  box.innerHTML = '';
  if(!a.produtos.length){
    box.innerHTML = '<div class="pdx-atalhos-vazio" style="padding:10px;">Nenhum produto neste atalho.</div>';
    return;
  }
  a.produtos.forEach((ref, i) => {
    const p = pdxProdMap.get(ref.produto_id);
    const row = document.createElement('div');
    row.className = 'pdx-cfg-prod';
    row.innerHTML = `<span class="n">${p ? escapeHtml(p.nome) : '<em>(produto não encontrado)</em>'}</span><span class="p">${p ? formatarReais(p.preco_venda) : ''}</span>
      <button type="button" data-a="up" title="Subir"${i === 0 ? ' disabled' : ''}>&uarr;</button>
      <button type="button" data-a="down" title="Descer"${i === a.produtos.length - 1 ? ' disabled' : ''}>&darr;</button>
      <button type="button" data-a="del" title="Remover do atalho">&times;</button>`;
    row.querySelectorAll('button').forEach(btn => btn.addEventListener('click', () => {
      const acao = btn.dataset.a;
      if(acao === 'del') a.produtos.splice(i, 1);
      else if(acao === 'up' && i > 0) [a.produtos[i - 1], a.produtos[i]] = [a.produtos[i], a.produtos[i - 1]];
      else if(acao === 'down' && i < a.produtos.length - 1) [a.produtos[i + 1], a.produtos[i]] = [a.produtos[i], a.produtos[i + 1]];
      pdxAtalhosSalvar();
      pdxCfgRenderProdutos();
      pdxCfgRenderListaSomente();
    }));
    box.appendChild(row);
  });
}

function pdxCfgCriar(){
  const inp = $('pdx-cfg-novo-nome');
  const nome = inp.value.trim().slice(0, 40);
  if(!nome){ inp.focus(); return; }
  if(pdxAtalhos.length >= PDX_MAX_ATALHOS){ alert('Limite de atalhos atingido.'); return; }
  const a = { id: pdxNovoId(), nome, imagem: null, produtos: [] };
  pdxAtalhos.push(a);
  pdxCfgSel = a.id;
  pdxAtalhosSalvar();
  inp.value = '';
  pdxCfgRender();
}
$('btn-pdx-cfg-novo').addEventListener('click', pdxCfgCriar);
$('pdx-cfg-novo-nome').addEventListener('keydown', (e) => { if(e.key === 'Enter'){ e.preventDefault(); pdxCfgCriar(); } });
