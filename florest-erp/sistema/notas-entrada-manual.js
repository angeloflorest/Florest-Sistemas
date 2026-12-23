export function quantidadeEntradaManual(valor) {
  const texto = String(valor).trim().replace(',', '.');
  return /^[0-9]{1,10}(?:\.[0-9]{1,4})?$/.test(texto) && Number(texto) > 0 ? texto : null;
}

export function montarEntradaManual({ client, obterEmpresaId, atualizar, camposTituloEntrada, erroBanco }) {
  const $ = id => document.getElementById(id);
  let lerFinanceiro;
  const modal = $('modal-entrada-manual'), form = $('nem-form'), campos = $('nem-campos');
  const produto = $('nem-busca'), fornecedor = $('nem-fornecedor'), lista = $('nem-itens');
  const salvar = $('nem-salvar'), fechar = $('nem-fechar'), msg = $('nem-msg');
  const selecionados = new Map();
  let aberto = false, ocupado = false, empresa, id, fornecedorId;
  let versao = 0, buscaProduto = 0, buscaFornecedor = 0, timerProduto, timerFornecedor;
  const informar = (texto, erro = false) => {
    msg.textContent = texto;
    msg.className = texto ? (erro ? 'msg error' : 'msg success') : '';
  };
  const botao = (texto, aoClicar, classe = 'btn-secondary') => {
    const el = document.createElement('button');
    el.type = 'button'; el.className = classe; el.textContent = texto;
    el.addEventListener('click', aoClicar);
    return el;
  };
  function estadoLista() {
    $('nem-vazio').classList.toggle('hidden', selecionados.size !== 0);
    salvar.disabled = ocupado || selecionados.size === 0;
  }
  function adicionar(p) {
    if (ocupado) return;
    if (selecionados.has(p.id)) { selecionados.get(p.id).qtd.focus(); return; }
    if (selecionados.size >= 200) { informar('O limite é de 200 produtos por entrada.', true); return; }
    const linha = document.createElement('div');
    linha.className = 'lista-item';
    linha.style.cssText = 'display:flex;align-items:center;gap:8px;flex-wrap:wrap;padding:6px 0';
    const nome = document.createElement('span');
    nome.className = 'lista-info';
    nome.style.cssText = 'overflow-wrap:anywhere;flex:1 1 150px';
    const unidade = p.unidade_comercial || '';
    nome.textContent = unidade ? p.nome + ' (' + unidade + ')' : p.nome;
    const qtd = document.createElement('input');
    qtd.type = 'text'; qtd.inputMode = 'decimal'; qtd.maxLength = 15;
    qtd.value = '1';
    qtd.style.cssText = 'width:86px;padding:8px;border:1px solid var(--border);border-radius:6px';
    qtd.setAttribute('aria-label', 'Quantidade de ' + p.nome + (unidade ? ', em ' + unidade : ''));
    qtd.addEventListener('keydown', event => {
      if (event.key === 'Enter') { event.preventDefault(); produto.focus(); }
    });
    const remover = botao('Remover', () => {
      selecionados.delete(p.id); linha.remove(); estadoLista();
    }, 'link-btn');
    remover.setAttribute('aria-label', 'Remover ' + p.nome);
    linha.append(nome, qtd, remover);
    lista.append(linha); selecionados.set(p.id,{ p, qtd });
    buscaProduto++; produto.value = ''; $('nem-produtos').replaceChildren();
    estadoLista(); informar(''); qtd.focus(); qtd.select();
  }
  async function pesquisarProdutos(termo, pagina, req, anterior = []) {
    const saida = $('nem-produtos');
    try {
      const { data, error } = await client.rpc('notas_entrada_produtos_buscar',
        { p_termo: termo, p_pagina: pagina, p_gtins: null });
      if (error) throw error;
      if (!aberto || req !== buscaProduto) return;
      const encontrados = [...anterior, ...(data?.produtos || [])];
      saida.replaceChildren();
      for (const p of encontrados) {
        const rotulo = [p.codigo, p.nome, p.unidade_comercial].filter(Boolean).join(' · ');
        saida.append(botao(rotulo, () => adicionar(p)));
      }
      if (data?.tem_mais) saida.append(botao('Mais produtos', () => pesquisarProdutos(termo, pagina + 1, req, encontrados)));
      if (!encontrados.length) saida.textContent = 'Nenhum produto encontrado.';
    } catch {
      if (aberto && req === buscaProduto) saida.textContent = 'Não foi possível buscar. Digite novamente para tentar.';
    }
  }
  produto.addEventListener('input', () => {
    const req = ++buscaProduto, termo = produto.value.trim();
    clearTimeout(timerProduto);
    $('nem-produtos').textContent = termo ? 'Buscando...' : '';
    if (termo) timerProduto = setTimeout(() => pesquisarProdutos(termo, 0, req), 220);
  });
  produto.addEventListener('keydown', event => {
    if (event.key !== 'Enter') return;
    event.preventDefault(); $('nem-produtos').querySelector('button')?.focus();
  });

  fornecedor.addEventListener('input', () => {
    const req = ++buscaFornecedor, termo = fornecedor.value.trim(), saida = $('nem-fornecedores');
    fornecedorId = null; clearTimeout(timerFornecedor); saida.replaceChildren();
    if (termo.length < 2) return;
    timerFornecedor = setTimeout(async () => {
      const padrao = '%' + termo.replace(/[\\%_]/g, '\\$&') + '%';
      try {
        const { data, error } = await client.from('fornecedores').select('id,razao_social,nome_fantasia')
          .eq('empresa_id',empresa).ilike('razao_social',padrao).order('razao_social').order('id').limit(8);
        if (!aberto || req !== buscaFornecedor || error) return;
        for (const f of data || []) saida.append(botao(f.razao_social, () => {
          fornecedorId = f.id; fornecedor.value = f.razao_social;
          buscaFornecedor++; saida.replaceChildren(); produto.focus();
        }));
      } catch { /* Digitar o nome sem vínculo continua disponível. */ }
    },220);
  });
  fornecedor.addEventListener('keydown', event => {
    if (event.key === 'Enter') { event.preventDefault(); produto.focus(); }
  });

  function encerrar() {
    if (ocupado) return;
    aberto = false; versao++; buscaProduto++; buscaFornecedor++;
    clearTimeout(timerProduto); clearTimeout(timerFornecedor);
    modal.classList.add('hidden'); $('btn-entrada-manual').focus();
  }
  fechar.addEventListener('click', encerrar);
  modal.addEventListener('keydown', (e) => { if (e.key === 'Escape') { e.preventDefault(); encerrar(); } });
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (!aberto || ocupado || !selecionados.size) return;
    const itens = [];
    for (const [produto_id,{p,qtd}] of selecionados) {
      const quantidade = quantidadeEntradaManual(qtd.value);
      if (!quantidade) {
        informar('Informe uma quantidade positiva para ' + p.nome + ', com até 4 casas decimais.', true);
        qtd.focus(); return;
      }
      itens.push({produto_id,quantidade});
    }
    ocupado = true; campos.disabled = true; fechar.disabled = true; estadoLista();
    informar('Salvando entrada...');
    let confirmado = false, financeiro;
    try {
      financeiro=lerFinanceiro();
      const {data,error} = await client.rpc(financeiro?'entrada_manual_titulo':'notas_entrada_manual_confirmar',{
        ...(financeiro?{p_financeiro:financeiro}:{}),
        p_empresa:empresa, p_id:id,
        p_entrada:{ numero:$('nem-numero').value.trim(), fornecedor_id:fornecedorId,
          fornecedor_nome:fornecedor.value.trim(), itens }
      });
      if (error) throw error;
      if (data !== id) throw new Error('Não foi possível confirmar a resposta do servidor.');
      confirmado = true;
    } catch (error) {
      informar((erroBanco(error) || error.message || 'Erro ao confirmar a entrada.') +
        ' Você pode tentar confirmar novamente nesta mesma janela.', true);
    } finally {
      ocupado = false; campos.disabled = false; fechar.disabled = false; estadoLista();
    }
    if (confirmado) {
      encerrar(); atualizar(financeiro?'Entrada salva e título gerado em Contas a Pagar.':'Entrada manual salva. Estoque atualizado.');
    }
  });
  return async function abrir() {
    if (aberto) return;
    const sessao = ++versao, ativa = await obterEmpresaId();
    if (sessao !== versao || !ativa) return;
    empresa = ativa; id = globalThis.crypto.randomUUID(); fornecedorId = null;
    form.reset(); lerFinanceiro=camposTituloEntrada($('nem-financeiro'),false); selecionados.clear();
    lista.replaceChildren(); $('nem-produtos').replaceChildren(); $('nem-fornecedores').replaceChildren();
    estadoLista(); informar(''); aberto = true; modal.classList.remove('hidden'); produto.focus();
  };
}
