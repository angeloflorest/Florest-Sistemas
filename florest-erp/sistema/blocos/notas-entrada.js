// ---------- Notas de Entrada ----------
let neCalcularConversao,neDadosConversao,neConflitoVinculo,neValidarVinculo,neBuscarProdutos,neCarregarGtins,nePrepararVinculos,neMontarPesquisa,neAbrirCadastro,neMontarConversao;
let notaEmConferencia = null;
let abrirEntradaManual;
$('btn-entrada-manual').addEventListener('click', async () => {
  const btn = $('btn-entrada-manual'), status = $('nem-status');
  if(btn.disabled) return;
  btn.disabled = true;
  status.textContent = ''; status.className = '';
  try {
    if(!abrirEntradaManual){
      const { montarEntradaManual } = await import(new URL('./notas-entrada-manual.js?v=20261223cp', location.href).href);
      abrirEntradaManual = montarEntradaManual({
        client: supabase, obterEmpresaId, camposTituloEntrada, erroBanco: (e) => e.message,
        atualizar: (texto) => {
          status.textContent = texto; status.className = 'msg success';
          carregarNotasEntrada();
        },
      });
    }
    await abrirEntradaManual();
  } catch {
    status.textContent = 'Não foi possível abrir a entrada manual. Tente novamente.';
    status.className = 'msg error';
  } finally {
    btn.disabled = false;
  }
});

function neStatusInfo(status){
  const mapa = {
    em_conferencia: { texto: 'Em conferência', classe: 'status-aviso2' },
    confirmada: { texto: 'Entrada confirmada', classe: 'status-ok' },
    cancelada: { texto: 'Cancelada', classe: 'status-baixo' },
  };
  return mapa[status] || { texto: status, classe: 'status-neutro' };
}

function camposTituloEntrada(container,obrigatorio){
  const m=modulosComerciais;
  const opcoes=['PDV',...(m.bar?['BAR']:[]),...(m.gastronomia?['GASTRONOMIA']:[])];
  container.innerHTML=`
    <div class="modal-section-label">Contas a Pagar</div>
    <label class="field">Valor total da compra (R$)${obrigatorio?'':' · opcional'}
      <input class="inp" inputmode="decimal" data-valor placeholder="0,00" ${obrigatorio?'required':''}>
    </label>
    <div data-dados>
      <label class="field">Vencimento<input class="inp" type="date" data-vence value="${dataLocalISO(new Date())}"></label>
      ${m.express ? '<p>Origem automática · Express</p>' :
        '<label class="field">Origem financeira<select class="inp" data-origem>'+opcoes.map(o=>'<option>'+o+'</option>').join('')+'</select></label>'}
      <p class="modal-section-hint">Será gerado um título em aberto. A saída ocorre apenas na liquidação.</p>
    </div>`;
  const valor=container.querySelector('[data-valor]'), vence=container.querySelector('[data-vence]');
  const alternar=()=>{container.querySelector('[data-dados]').hidden=!obrigatorio&&!valor.value.trim();};
  valor.oninput=alternar;
  alternar();
  return ()=>{
    const texto=valor.value.trim();
    if(!obrigatorio&&!texto) return null;
    if(!/^(?:[0-9]{1,12}|[0-9]{1,3}(?:[.][0-9]{3}){1,3})(?:,[0-9]{1,2})?$/.test(texto) &&
       !/^[0-9]{1,12}[.][0-9]{1,2}$/.test(texto)) throw Error('Informe o total em reais, por exemplo 1.250,50.');
    const total=/[.][0-9]{1,2}$/.test(texto)?texto:texto.replaceAll('.','').replace(',','.');
    if(Number(total)<=0 || !vence.value) throw Error('Informe valor positivo e vencimento.');
    return {valor:total,vencimento:vence.value,origem:m.express?'EXPRESS':container.querySelector('[data-origem]').value};
  };
}

async function carregarNotasEntrada(){
  const empresaId = await obterEmpresaId();
  if(!empresaId) return;
  if($('tabela-notas-entrada-body')?.closest('.table-card')?.classList.contains('hidden')) return;
  const { data, error } = await supabase
    .from('notas_entrada')
    .select('id, data_entrada, numero, origem, fornecedor_manual_nome, valor_total, status, fornecedores(razao_social, cnpj)')
    .eq('empresa_id', empresaId)
    .order('criado_em', { ascending: false });

  const body = $('tabela-notas-entrada-body');
  const empty = $('notas-entrada-empty');
  body.innerHTML = '';

  if(error || !data || data.length === 0){
    empty.classList.remove('hidden');
    return;
  }
  empty.classList.add('hidden');

  for(const nota of data){
    const { count } = await supabase.from('notas_entrada_itens').select('id', { count: 'exact', head: true }).eq('nota_entrada_id', nota.id);
    const status = neStatusInfo(nota.status);
    const manual = nota.origem === 'manual';
    const tr = document.createElement('tr');
    tr.innerHTML = `
      <td>${new Date(nota.data_entrada + 'T12:00:00').toLocaleDateString('pt-BR')}</td>
      <td>${escapeHtml(nota.numero || '—')}${manual ? '<br><small>Entrada manual</small>' : ''}</td>
      <td>${escapeHtml(nota.fornecedores?.razao_social || nota.fornecedor_manual_nome || '—')}</td>
      <td>${escapeHtml(nota.fornecedores?.cnpj || '—')}</td>
      <td>${manual && !Number(nota.valor_total) ? '—' : formatarReais(nota.valor_total)}</td>
      <td>${count ?? '—'}</td>
      <td><span class="status-badge ${status.classe}">${status.texto}</span></td>
      <td style="text-align:right;"><button class="link-btn btn-ver-nota-entrada" data-id="${nota.id}">Ver</button></td>
    `;
    tr.querySelector('.btn-ver-nota-entrada').addEventListener('click', () => abrirDetalheNotaEntrada(nota.id));
    body.appendChild(tr);
  }
}

async function abrirDetalheNotaEntrada(notaId){
  // Correção da auditoria de isolamento multiempresa (item D.2): filtro explícito por empresa_id,
  // reforçando a RLS já existente, pelo mesmo padrão já aplicado na tela Fiscal.
  const empresaId = await obterEmpresaId();
  const { data: nota } = await supabase.from('notas_entrada').select('*, fornecedores(razao_social, cnpj)').eq('empresa_id', empresaId).eq('id', notaId).single();
  if(!nota) return;
  const { data: itens } = await supabase.from('notas_entrada_itens').select('*').eq('empresa_id', empresaId).eq('nota_entrada_id', notaId);
  if(nota.origem === 'manual'){
    $('ne-detalhe-titulo').textContent = 'Entrada manual' + (nota.numero ? ' · ' + nota.numero : '');
    let html = '<div class="modal-section-hint">Fornecedor: ' + escapeHtml(nota.fornecedores?.razao_social || nota.fornecedor_manual_nome || '—') + ' · Movimentação de estoque</div>';
    html += '<div class="modal-section-label">Produtos</div>';
    for(const it of itens || []){
      html += '<div class="lista-item"><div class="lista-info"><div class="lista-titulo">' + escapeHtml(it.descricao) +
        '</div><div class="lista-sub">Entrada: ' + formatarQuantidade(it.quantidade) + ' ' + escapeHtml(it.unidade_comercial || '') +
        ' · Estoque: ' + formatarQuantidade(it.quantidade_estoque_anterior) + ' → ' + formatarQuantidade(it.quantidade_estoque_nova) + '</div></div></div>';
    }
    const detalhe=$('ne-detalhe-conteudo');
    detalhe.innerHTML=html;
    if(Number(nota.valor_total)>0){
      detalhe.insertAdjacentHTML('beforeend','<p>Compra de '+formatarReais(nota.valor_total)+' · Consulte Contas a Pagar.</p>');
    }else if(nota.status==='confirmada'){
      const form=document.createElement('form');
      form.innerHTML='<div></div><button class="btn-accent" type="submit">Gerar título a pagar</button><p role="status"></p>';
      detalhe.append(form);
      const ler=camposTituloEntrada(form.firstElementChild,true);
      const btn=form.querySelector('button'), msg=form.querySelector('[role=status]');
      form.onsubmit=async ev=>{
        ev.preventDefault();
        if(btn.disabled)return;
        btn.disabled=true;
        try{
          const fin=ler();
          const {error}=await supabase.rpc('entrada_manual_titulo',{p_empresa:empresaId,p_id:notaId,p_entrada:null,p_financeiro:fin});
          if(error)throw error;
          form.textContent='Título vinculado em Contas a Pagar · '+formatarReais(Number(fin.valor))+'. Estoque mantido.';
          carregarNotasEntrada();
        }catch(err){msg.textContent=err.message;btn.disabled=false;}
      };
    }
    $('modal-detalhe-nota').classList.remove('hidden');
    return;
  }
  const { data: parcelas } = await supabase.from('despesas').select('*').eq('empresa_id', empresaId).eq('nota_entrada_id', notaId).order('vencimento');

  $('ne-detalhe-titulo').textContent = 'Nota de entrada #' + (nota.numero || '—');

  let html = `<div class="modal-section-hint" style="margin-top:0;">Fornecedor: ${escapeHtml(nota.fornecedores ? nota.fornecedores.razao_social : '—')} · Chave: ${escapeHtml(nota.chave_acesso)}</div>`;
  html += '<div class="modal-section-label">Produtos</div>';
  html += '<div class="ne-item-row" style="font-weight:700; font-size:11px; text-transform:uppercase; color:var(--ink-soft);"><span>Descrição</span><span>Qtd.</span><span>Vl. unit.</span><span>Vl. total</span><span>Estoque</span></div>';
  (itens || []).forEach(it => {
    html += `<div class="ne-item-row"><span>${escapeHtml(it.descricao)}${it.fator_conversao!=null?'<br><small>Estoque: '+formatarQuantidade(it.quantidade_recebida)+' '+escapeHtml(it.unidade_compra)+' × '+Number(it.fator_conversao).toLocaleString('pt-BR',{maximumFractionDigits:6})+' = '+formatarQuantidade(it.quantidade_estoque_entrada)+' '+escapeHtml(it.unidade_estoque)+' · Custo por unidade: R$ '+Number(it.custo_unitario_estoque).toLocaleString('pt-BR',{minimumFractionDigits:4,maximumFractionDigits:4})+'</small>':''}</span><span>${formatarQuantidade(it.quantidade)}</span><span>${formatarReais(it.valor_unitario)}</span><span>${formatarReais(it.valor_total)}</span><span>${formatarQuantidade(it.quantidade_estoque_anterior)} → ${formatarQuantidade(it.quantidade_estoque_nova)}</span></div>`;
  });

  html += '<div class="modal-section-label">Financeiro</div>';
  (parcelas || []).forEach(p => {
    const badge = p.status === 'pago' ? 'status-ok' : 'status-aviso2';
    html += `<div class="lista-item"><span class="status-badge ${badge}">${p.status === 'pago' ? 'Pago' : 'Pendente'}</span><div class="lista-info"><div class="lista-titulo">${escapeHtml(p.descricao)}</div><div class="lista-sub">${formatarReais(p.valor)} · Vencimento ${new Date(p.vencimento + 'T12:00:00').toLocaleDateString('pt-BR')}</div></div></div>`;
  });

  $('ne-detalhe-conteudo').innerHTML = html;
  $('modal-detalhe-nota').classList.remove('hidden');
}
$('btn-fechar-detalhe-nota').addEventListener('click', () => $('modal-detalhe-nota').classList.add('hidden'));
$('modal-detalhe-nota').addEventListener('click', (e) => { if(e.target.id === 'modal-detalhe-nota') $('modal-detalhe-nota').classList.add('hidden'); });

// ---------- Parser de XML da NF-e (layout nacional, tags padrão) ----------
function texto(elemento, tag){
  if(!elemento) return '';
  const el = elemento.getElementsByTagName(tag)[0];
  return el ? el.textContent.trim() : '';
}

function extrairCstOuCsosn(itemXml){
  const icms = itemXml.getElementsByTagName('ICMS')[0];
  if(!icms) return { orig: '', cst: '' };
  const grupo = icms.children[0]; // ex: ICMS00, ICMS20, ICMSSN102...
  if(!grupo) return { orig: '', cst: '' };
  const orig = texto(grupo, 'orig');
  const cst = texto(grupo, 'CST') || texto(grupo, 'CSOSN');
  return { orig, cst };
}
function extrairCstSimples(itemXml, grupoTag){
  const bloco = itemXml.getElementsByTagName(grupoTag)[0];
  if(!bloco || !bloco.children[0]) return '';
  return texto(bloco.children[0], 'CST');
}

function parseXmlNFe(xmlTexto){
  const parser = new DOMParser();
  const doc = parser.parseFromString(xmlTexto, 'application/xml');

  if(doc.getElementsByTagName('parsererror').length > 0){
    throw new Error('Arquivo XML inválido ou corrompido.');
  }

  const infNFe = doc.getElementsByTagName('infNFe')[0];
  if(!infNFe){
    throw new Error('Este arquivo não parece ser o XML de uma NF-e (tag infNFe não encontrada).');
  }

  const chaveAtributo = infNFe.getAttribute('Id') || '';
  const chaveAcesso = chaveAtributo.replace(/^NFe/, '');

  const ide = infNFe.getElementsByTagName('ide')[0];
  const emit = infNFe.getElementsByTagName('emit')[0];
  const enderEmit = emit ? emit.getElementsByTagName('enderEmit')[0] : null;
  const total = infNFe.getElementsByTagName('ICMSTot')[0];

  const itens = [];
  const detList = infNFe.getElementsByTagName('det');
  for(let i = 0; i < detList.length; i++){
    const det = detList[i];
    const prod = det.getElementsByTagName('prod')[0];
    if(!prod) continue;
    const { orig, cst } = extrairCstOuCsosn(det);
    itens.push({
      codigo_fornecedor: texto(prod, 'cProd'),
      gtin: (() => { const g = texto(prod, 'cEAN'); return (g && g !== 'SEM GTIN') ? g : ''; })(),
      descricao: texto(prod, 'xProd'),
      ncm: texto(prod, 'NCM'),
      cest: texto(prod, 'CEST'),
      cfop: texto(prod, 'CFOP'),
      unidade_comercial: texto(prod, 'uCom'),
      quantidade: parseFloat(texto(prod, 'qCom')) || 0,
      valor_unitario: parseFloat(texto(prod, 'vUnCom')) || 0,
      valor_total: parseFloat(texto(prod, 'vProd')) || 0,
      origem_mercadoria: orig,
      cst_csosn: cst,
      cst_pis: extrairCstSimples(det, 'PIS'),
      cst_cofins: extrairCstSimples(det, 'COFINS'),
    });
  }

  const parcelasXml = [];
  const dupList = infNFe.getElementsByTagName('dup');
  for(let i = 0; i < dupList.length; i++){
    const dup = dupList[i];
    parcelasXml.push({
      vencimento: texto(dup, 'dVenc'),
      valor: parseFloat(texto(dup, 'vDup')) || 0,
    });
  }

  return {
    chave_acesso: chaveAcesso,
    numero: texto(ide, 'nNF'),
    serie: texto(ide, 'serie'),
    data_emissao: texto(ide, 'dhEmi'),
    valor_produtos: parseFloat(texto(total, 'vProd')) || 0,
    valor_desconto: parseFloat(texto(total, 'vDesc')) || 0,
    valor_frete: parseFloat(texto(total, 'vFrete')) || 0,
    valor_outras_despesas: parseFloat(texto(total, 'vOutro')) || 0,
    valor_total: parseFloat(texto(total, 'vNF')) || 0,
    xml_conteudo: xmlTexto,
    fornecedor: {
      cnpj: texto(emit, 'CNPJ') || texto(emit, 'CPF'),
      razao_social: texto(emit, 'xNome'),
      nome_fantasia: texto(emit, 'xFant'),
      inscricao_estadual: texto(emit, 'IE'),
      endereco: texto(enderEmit, 'xLgr'),
      numero: texto(enderEmit, 'nro'),
      complemento: texto(enderEmit, 'xCpl'),
      bairro: texto(enderEmit, 'xBairro'),
      municipio: texto(enderEmit, 'xMun'),
      uf: texto(enderEmit, 'UF'),
      cep: texto(enderEmit, 'CEP'),
      telefone: texto(enderEmit, 'fone'),
      codigo_ibge_municipio: texto(enderEmit, 'cMun'),
    },
    itens,
    parcelasXml,
  };
}

// ---------- Fluxo de importação ----------
$('btn-importar-xml').addEventListener('click', () => {
  notaEmConferencia = null;
  $('ne-msg').innerHTML = '';
  $('ne-arquivo-xml').value = '';
  $('ne-conferencia').classList.add('hidden');
  $('ne-passo-arquivo').classList.remove('hidden');
  $('btn-confirmar-entrada').classList.add('hidden');
  $('modal-importar-nota').classList.remove('hidden');
});
$('btn-cancelar-importar-nota').addEventListener('click', () => $('modal-importar-nota').classList.add('hidden'));
$('modal-importar-nota').addEventListener('click', (e) => { if(e.target.id === 'modal-importar-nota') $('modal-importar-nota').classList.add('hidden'); });

$('ne-arquivo-xml').addEventListener('change', async (e) => {
  const arquivo = e.target.files[0];
  if(!arquivo) return;

  $('ne-msg').innerHTML = '';

  try{
    const texto = await arquivo.text();
    const dados = parseXmlNFe(texto);

    // Chave de acesso precisa ter exatamente 44 dígitos numéricos — nunca confiar
    // cegamente no que veio do XML (o backend revalida isso de novo).
    if(!/^[0-9]{44}$/.test(dados.chave_acesso || '')){
      $('ne-msg').innerHTML = '<div class="msg error">Não foi possível identificar uma chave de acesso válida de 44 dígitos neste XML.</div>';
      return;
    }

    // Trava contra duplicidade (checagem imediata; a garantia final é no banco)
    const { data: existente } = await supabase
      .from('notas_entrada')
      .select('id')
      .eq('chave_acesso', dados.chave_acesso)
      .maybeSingle();

    if(existente){
      $('ne-msg').innerHTML = '<div class="msg error">Esta Nota Fiscal já foi lançada.</div>';
      return;
    }

    // A coluna cnpj armazena CPF ou CNPJ do fornecedor.
    const { data: fornecedorEncontrado } = await supabase
      .from('fornecedores')
      .select('id, razao_social')
      .eq('cnpj', dados.fornecedor.cnpj)
      .maybeSingle();

    dados.fornecedor.id = fornecedorEncontrado ? fornecedorEncontrado.id : null;
    dados.fornecedor.nomeEncontrado = fornecedorEncontrado ? fornecedorEncontrado.razao_social : null;

    // Verifica compatibilidade antes de aceitar a prévia de conversão.
    ({neCalcularConversao,neDadosConversao,neConflitoVinculo,neValidarVinculo,neBuscarProdutos,neCarregarGtins,nePrepararVinculos,neMontarPesquisa,neAbrirCadastro,neMontarConversao}=await import(new URL('./notas-entrada.js?v=20261125-vinculos-fornecedor', location.href).href));
    await neBuscarProdutos(supabase);
    const {itens,produtosPorId}=await nePrepararVinculos(supabase,dados);
    dados.itens=itens;

    notaEmConferencia = dados;
    notaEmConferenciaProdutosPorId = produtosPorId;
    renderConferenciaNota();
  } catch(err){
    $('ne-msg').innerHTML = `<div class="msg error">${escapeHtml(err.message || 'Não foi possível ler o arquivo XML.')}</div>`;
  }
});

let notaEmConferenciaProdutosPorId = {};

function renderConferenciaNota(){
  const d = notaEmConferencia;

  $('ne-passo-arquivo').classList.add('hidden');
  $('ne-conferencia').classList.remove('hidden');
  $('btn-confirmar-entrada').classList.remove('hidden');

  $('ne-dados-nota').innerHTML =
    `Número: <strong>${escapeHtml(d.numero || '—')}</strong> · Série: <strong>${escapeHtml(d.serie || '—')}</strong><br>
     Chave: ${escapeHtml(d.chave_acesso)}<br>
     Valor dos produtos: ${formatarReais(d.valor_produtos)} · Frete: ${formatarReais(d.valor_frete)} · Desconto: ${formatarReais(d.valor_desconto)}<br>
     <strong>Valor total: ${formatarReais(d.valor_total)}</strong>`;

  if(d.fornecedor.id){
    $('ne-fornecedor-encontrado').classList.remove('hidden');
    $('ne-fornecedor-novo').classList.add('hidden');
    $('ne-fornecedor-nome-encontrado').textContent = d.fornecedor.nomeEncontrado;
  } else {
    $('ne-fornecedor-encontrado').classList.add('hidden');
    $('ne-fornecedor-novo').classList.remove('hidden');
    $('ne-forn-cnpj').value = d.fornecedor.cnpj;
    $('ne-forn-razao').value = d.fornecedor.razao_social;
    $('ne-forn-fantasia').value = d.fornecedor.nome_fantasia;
    $('ne-forn-ie').value = d.fornecedor.inscricao_estadual;
    $('ne-forn-municipio').value = d.fornecedor.municipio;
    $('ne-forn-uf').value = d.fornecedor.uf;
  }

  const listaItens = $('ne-itens-lista');
  listaItens.innerHTML = '';
  d.itens.forEach((item, idx) => {
    const row = document.createElement('div');
    row.className = 'ne-item-row';

    row.innerHTML = `
      <h4>${escapeHtml(item.descricao)}</h4>
      <p class="ne-xml-dados">XML: ${formatarQuantidade(item.quantidade)} ${escapeHtml(item.unidade_comercial)} ·
        ${formatarReais(item.valor_unitario)} por ${escapeHtml(item.unidade_comercial)} ·
        Total do item: ${formatarReais(item.valor_total)}
        ${item.codigo_fornecedor ? ' · Cód. fornecedor: '+escapeHtml(item.codigo_fornecedor) : ''}
        ${item.gtin ? ' · GTIN: '+escapeHtml(item.gtin) : ''}</p>
      <details>
        <summary>Vincular ou cadastrar produto</summary>
        <div class="ne-pesquisa-produto"></div>
      </details>
      <div class="ne-alerta-vinculo hidden">
        <p></p>
        <label><input type="checkbox"> Confirmo usar o produto selecionado somente nesta nota</label>
      </div>
      <div class="ne-conversao-embalagem"></div>
      <div class="ne-status-vinculo" role="status"></div>
    `;
    listaItens.appendChild(row);

    const getProduct=()=>notaEmConferenciaProdutosPorId[item.produto_id];
    const vinculo=row.querySelector('summary');
    const linkedProduct=notaEmConferenciaProdutosPorId[item.vinculo_fornecedor_id];
    const alerta=row.querySelector('.ne-alerta-vinculo');
    const confirmacao=alerta.querySelector('input');
    alerta.querySelector('p').textContent=linkedProduct?
      'O código '+item.codigo_fornecedor+' deste fornecedor está vinculado a '+linkedProduct.nome+'. Confira o produto selecionado.':'';
    confirmacao.onchange=()=>{
      item.confirmou_vinculo_apenas_nota=confirmacao.checked;
      avaliarVinculoItem(idx,row);
      atualizarResumoNota();
    };
    const atualizarVinculo=()=>{
      const product=getProduct();
      alerta.classList.toggle('hidden',!neConflitoVinculo(item));
      vinculo.textContent=product?'Produto: '+product.nome+' · Alterar vínculo':'Vincular ou cadastrar produto';
    };
    atualizarVinculo();
    const conversion=neMontarConversao(row.querySelector('.ne-conversao-embalagem'),item,{
      getProduct,
      canEditPrice:podeAcessar('produtos')||podeAcessar('estoque'),
      onChange:()=>{avaliarVinculoItem(idx,row);atualizarResumoNota()},
    });
    neMontarPesquisa(row.querySelector('.ne-pesquisa-produto'),{
      client:supabase,
      selected:getProduct(),
      linkedProduct,
      isCurrent:()=>notaEmConferencia===d&&row.isConnected,
      onCreate:save=>neAbrirCadastro(row,item,save),
      onSelect:(product,newStock)=>{
        const changed=item.produto_id!==(product?.id||null);
        if(product)notaEmConferenciaProdutosPorId[product.id]=product;
        item.produto_id=product?.id||null;
        item.vinculo_origem=null;
        if(changed){
          confirmacao.checked=false;
          item.confirmou_vinculo_apenas_nota=false;
          conversion.reset(newStock);
        }
        else if(newStock)conversion.setStock(newStock);
        atualizarVinculo();
        row.querySelector('details').open=false;
      },
    });

    avaliarVinculoItem(idx, row);
  });

  // Pagamento: pré-preenche com À vista (valor total), ou sugere parcelas se o XML tiver duplicatas
  $('ne-avista-valor').value = d.valor_total.toFixed(2);
  $('ne-avista-data').value = new Date().toISOString().slice(0,10);
  $('ne-prazo-primeiro-venc').value = new Date().toISOString().slice(0,10);
  $('ne-prazo-qtd').value = d.parcelasXml.length > 0 ? d.parcelasXml.length : 1;

  ativarAbaPagamento('avista');
  atualizarResumoNota();
}

// A quantidade e o valor fiscal do item permanecem intactos; a entrada usa a conversão separada.
function avaliarVinculoItem(idx,row){
 const item=notaEmConferencia.itens[idx],produto=notaEmConferenciaProdutosPorId[item.produto_id],status=row.querySelector('.ne-status-vinculo');
 try{neValidarVinculo(item);const c=neCalcularConversao(item,produto);if(produto?.ativo===false)throw Error('Produto inativo. Vincule um produto ativo ou reative o cadastro.');item.unidade_bloqueante=c.exigeConfirmacao&&!item.conversao_confirmada;item.estoque_atual=produto?.quantidade_estoque||0;status.textContent=item.preco_venda_invalido?'Informe um preço de venda válido, com até duas casas decimais.':produto?'Estoque atual: '+formatarQuantidade(item.estoque_atual)+' '+c.unidadeEstoque:'Novo produto será cadastrado ao confirmar a nota.';}
 catch(e){item.unidade_bloqueante=true;status.textContent=e.message}
}

function ativarAbaPagamento(qual){
  $('ne-tab-avista').classList.toggle('active', qual === 'avista');
  $('ne-tab-aprazo').classList.toggle('active', qual === 'aprazo');
  $('ne-pagamento-avista').classList.toggle('hidden', qual !== 'avista');
  $('ne-pagamento-aprazo').classList.toggle('hidden', qual !== 'aprazo');
  atualizarResumoNota();
}
$('ne-tab-avista').addEventListener('click', () => ativarAbaPagamento('avista'));
$('ne-tab-aprazo').addEventListener('click', () => ativarAbaPagamento('aprazo'));

$('ne-avista-valor').addEventListener('input', atualizarResumoNota);

$('ne-btn-gerar-parcelas').addEventListener('click', () => {
  const d = notaEmConferencia;
  const qtd = Math.max(1, parseInt($('ne-prazo-qtd').value, 10) || 1);
  const intervalo = Math.max(1, parseInt($('ne-prazo-intervalo').value, 10) || 30);
  const primeiroVenc = new Date($('ne-prazo-primeiro-venc').value + 'T12:00:00');

  const valorParcela = Math.floor((d.valor_total / qtd) * 100) / 100;
  const parcelas = [];
  let somaParcial = 0;
  for(let i = 0; i < qtd; i++){
    const venc = new Date(primeiroVenc);
    venc.setDate(venc.getDate() + intervalo * i);
    let valor = valorParcela;
    if(i === qtd - 1) valor = Math.round((d.valor_total - somaParcial) * 100) / 100; // ajusta arredondamento na última
    somaParcial += valor;
    parcelas.push({ vencimento: venc.toISOString().slice(0,10), valor });
  }

  renderParcelas(parcelas);
});

function renderParcelas(parcelas){
  const container = $('ne-parcelas-lista');
  container.innerHTML = '';
  parcelas.forEach((p, idx) => {
    const row = document.createElement('div');
    row.className = 'ne-parcela-row';
    row.innerHTML = `
      <span>${idx + 1}ª</span>
      <input type="date" class="ne-parcela-venc" data-idx="${idx}" value="${p.vencimento}">
      <input type="number" step="0.01" class="ne-parcela-valor" data-idx="${idx}" value="${p.valor}">
      <button type="button" class="cart-remove ne-parcela-remover" data-idx="${idx}">×</button>
    `;
    container.appendChild(row);
  });
  container.querySelectorAll('.ne-parcela-venc, .ne-parcela-valor').forEach(el => el.addEventListener('input', atualizarResumoNota));
  container.querySelectorAll('.ne-parcela-remover').forEach(btn => btn.addEventListener('click', (e) => {
    e.target.closest('.ne-parcela-row').remove();
    atualizarResumoNota();
  }));
  atualizarResumoNota();
}

function coletarParcelasAtuais(){
  const linhas = document.querySelectorAll('#ne-parcelas-lista .ne-parcela-row');
  return Array.from(linhas).map(row => ({
    vencimento: row.querySelector('.ne-parcela-venc').value,
    valor: parseFloat(row.querySelector('.ne-parcela-valor').value) || 0,
  }));
}

function atualizarResumoNota(){
  if(!notaEmConferencia) return;
  const d = notaEmConferencia;
  const ehAvista = $('ne-tab-avista').classList.contains('active');

  let somaPagamento = 0;
  if(ehAvista){
    somaPagamento = parseFloat($('ne-avista-valor').value) || 0;
  } else {
    somaPagamento = coletarParcelasAtuais().reduce((s, p) => s + p.valor, 0);
  }

  const divergencia = Math.abs(somaPagamento - d.valor_total) > 0.01;
  const divEl = $('ne-pagamento-divergencia');
  if(divergencia){
    divEl.classList.remove('hidden');
    divEl.textContent = `O pagamento informado (${formatarReais(somaPagamento)}) não confere com o valor total da nota (${formatarReais(d.valor_total)}). Corrija antes de confirmar.`;
  } else {
    divEl.classList.add('hidden');
  }

  const unidadesBloqueando = d.itens.some(i => i.unidade_bloqueante);

  const precosInvalidos = d.itens.some(i => i.preco_venda_invalido);
  $('btn-confirmar-entrada').disabled = divergencia || unidadesBloqueando || precosInvalidos || $('btn-confirmar-entrada').dataset.confirmando === 'true';

  const novos = d.itens.filter(i => !i.produto_id || i.produto_id === '').length;
  $('ne-resumo').innerHTML =
    `Fornecedor: <strong>${escapeHtml(d.fornecedor.id ? d.fornecedor.nomeEncontrado : d.fornecedor.razao_social)}</strong><br>
     ${d.itens.length} item(ns) — ${d.itens.length - novos} localizado(s), ${novos} novo(s) a cadastrar<br>
     Pagamento: <strong>${ehAvista ? 'À vista' : 'A prazo (' + coletarParcelasAtuais().length + ' parcela(s))'}</strong> — ${formatarReais(somaPagamento)}
     ${unidadesBloqueando ? '<br><span style="color:var(--danger); font-weight:600;">Confira os vínculos e as conversões dos itens antes de continuar.</span>' : ''}`;
}

$('btn-confirmar-entrada').addEventListener('click', async () => {
  const d = notaEmConferencia;
  if(!d || $('btn-confirmar-entrada').disabled) return;
  // Produto inativo não recebe entrada em nota nova (o banco também recusa): reative o cadastro ou vincule a outro produto.
  const itensInativos = d.itens.filter(i => i.produto_id && notaEmConferenciaProdutosPorId[i.produto_id] && notaEmConferenciaProdutosPorId[i.produto_id].ativo === false);
  if(itensInativos.length){
    $('ne-msg').innerHTML = `<div class="msg error">Produto inativo na nota: ${itensInativos.map(i => escapeHtml(notaEmConferenciaProdutosPorId[i.produto_id].nome)).join(', ')}. Reative o produto em Produtos ou vincule o item a outro produto.</div>`;
    return;
  }

  const ehAvista = $('ne-tab-avista').classList.contains('active');
  const btn = $('btn-confirmar-entrada');
  $('ne-msg').innerHTML = '';

  const payload = {
    chave_acesso: d.chave_acesso,
    numero: d.numero || null,
    serie: d.serie || null,
    data_emissao: d.data_emissao || null,
    valor_produtos: d.valor_produtos,
    valor_desconto: d.valor_desconto,
    valor_frete: d.valor_frete,
    valor_outras_despesas: d.valor_outras_despesas,
    valor_total: d.valor_total,
    xml_conteudo: d.xml_conteudo,
    forma_pagamento: ehAvista ? 'a_vista' : 'a_prazo',
    fornecedor: {
      id: d.fornecedor.id || null,
      cnpj: d.fornecedor.cnpj,
      razao_social: d.fornecedor.id ? d.fornecedor.razao_social : $('ne-forn-razao').value.trim(),
      nome_fantasia: (d.fornecedor.id ? d.fornecedor.nome_fantasia : $('ne-forn-fantasia').value.trim()) || null,
      inscricao_estadual: (d.fornecedor.id ? d.fornecedor.inscricao_estadual : $('ne-forn-ie').value.trim()) || null,
      endereco: d.fornecedor.endereco || null,
      numero: d.fornecedor.numero || null,
      complemento: d.fornecedor.complemento || null,
      bairro: d.fornecedor.bairro || null,
      municipio: d.fornecedor.id ? d.fornecedor.municipio : ($('ne-forn-municipio').value.trim() || null),
      uf: d.fornecedor.id ? d.fornecedor.uf : ($('ne-forn-uf').value.trim() || null),
      cep: d.fornecedor.cep || null,
      telefone: d.fornecedor.telefone || null,
      codigo_ibge_municipio: d.fornecedor.codigo_ibge_municipio || null,
    },
    itens: d.itens.map(item => ({
      produto_id: item.produto_id || null,
      codigo_fornecedor: item.codigo_fornecedor || null,
      gtin: item.gtin || null,
      descricao: item.descricao,
      ncm: item.ncm || null,
      cest: item.cest || null,
      cfop: item.cfop || null,
      unidade_comercial: item.unidade_comercial || null,
      quantidade: item.quantidade,
      ...neDadosConversao(item,notaEmConferenciaProdutosPorId[item.produto_id]),
      valor_unitario: item.valor_unitario,
      valor_total: item.valor_total,
      origem_mercadoria: item.origem_mercadoria || null,
      cst_csosn: item.cst_csosn || null,
      cst_pis: item.cst_pis || null,
      cst_cofins: item.cst_cofins || null,
      preco_venda: item.produto_id ? null : item.preco_venda_editado,
      preco_venda_atualizado: item.produto_id ? item.preco_venda_editado : null,
    })),
    pagamento: ehAvista
      ? { valor: parseFloat($('ne-avista-valor').value) || 0, data: $('ne-avista-data').value }
      : { parcelas: coletarParcelasAtuais() },
  };

  btn.dataset.confirmando = 'true';
  btn.disabled = true;
  btn.textContent = 'Confirmando...';
  let error;
  try {
    ({error}=await supabase.rpc('notas_entrada_confirmar',{p_nota:payload}));
  } catch(err){
    error=err;
  } finally {
    delete btn.dataset.confirmando;
    btn.textContent = 'Confirmar entrada';
    atualizarResumoNota();
  }

  if(error){
    let msg = 'Erro ao confirmar entrada: ' + error.message;
    if(error.message.includes('já foi lançada') || (error.code==='23505' && error.message.includes('notas_entrada_empresa_id_chave_acesso_key'))){
      msg = 'Esta Nota Fiscal já foi lançada.';
    } else if(error.code==='23505' && error.message.includes('produto_fornecedor_empresa_forn_codigo_uk')){
      msg = 'O vínculo de um código deste fornecedor mudou ou está duplicado na nota. Reabra o XML e confira os produtos selecionados.';
    } else if(error.message.includes('chave de acesso válida')){
      msg = 'Não foi possível identificar uma chave de acesso válida de 44 dígitos neste XML.';
    }
    $('ne-msg').innerHTML = `<div class="msg error">${escapeHtml(msg)}</div>`;
    return;
  }

  $('modal-importar-nota').classList.add('hidden');
  notaEmConferencia = null;
  carregarNotasEntrada();
});
