// ---------- Financeiro ----------
let periodoFinanceiroAtual = 'hoje';

function getIntervaloPeriodo(periodo){
  const agora = new Date();
  let inicio = new Date(agora);
  inicio.setHours(0,0,0,0);

  if(periodo === 'semana'){
    const diaSemana = inicio.getDay(); // 0=domingo
    inicio.setDate(inicio.getDate() - diaSemana);
  } else if(periodo === 'mes'){
    inicio.setDate(1);
  }

  const fim = new Date(agora);
  fim.setHours(23,59,59,999);

  return { inicio, fim };
}

document.querySelectorAll('.period-tab-btn').forEach(btn => {
  btn.addEventListener('click', () => {
    document.querySelectorAll('.period-tab-btn').forEach(b => b.classList.remove('active'));
    btn.classList.add('active');
    periodoFinanceiroAtual = btn.dataset.periodo;
    carregarFinanceiro();
  });
});

async function carregarFinanceiro(){
  const { inicio, fim } = getIntervaloPeriodo(periodoFinanceiroAtual);

  const { data: vendasData, error: erroVendas } = await buscarTodos(() => supabase
    .from('vendas')
    .select('id, total, criado_em')
    .gte('criado_em', inicio.toISOString())
    .lte('criado_em', fim.toISOString())
    .is('cancelada_em', null)
    .order('criado_em', { ascending: true })
    .order('id', { ascending: true }));

  const { data: despesasData, error: erroDespesas } = await buscarTodos(() => supabase
    .from('despesas')
    .select('id, descricao, categoria, valor, data, cp_lote, origem_caixa, taxas_automaticas')
    .gte('data', inicio.toISOString().slice(0,10))
    .lte('data', fim.toISOString().slice(0,10))
    .order('data', { ascending: true })
    .order('id', { ascending: true }));

  if(erroVendas || erroDespesas){
    console.error(erroVendas || erroDespesas);
    return;
  }

  const totalEntradas = (vendasData || []).reduce((s, v) => s + Number(v.total), 0);
  const totalDespesas = (despesasData || []).reduce((s, d) => s + Number(d.valor), 0);
  const saldo = totalEntradas - totalDespesas;

  $('fin-entradas').textContent = formatarReais(totalEntradas);
  $('fin-despesas').textContent = formatarReais(totalDespesas);
  const saldoEl = $('fin-saldo');
  saldoEl.textContent = formatarReais(saldo);
  saldoEl.className = 'num ' + (saldo >= 0 ? 'saldo-positivo' : 'saldo-negativo');

  const lancamentos = [
    ...(vendasData || []).map(v => ({
      tipo: 'entrada',
      data: new Date(v.criado_em),
      descricao: 'Venda',
      valor: Number(v.total),
      id: null
    })),
    ...agruparDespesasTaxas(despesasData || []).map(d => ({
      tipo: 'despesa',
      data: new Date(d.data + 'T12:00:00'),
      descricao: d.descricao + (d.categoria ? ` (${d.categoria})` : ''),
      valor: Number(d.valor),
      id: d.cp_lote || d.origem_caixa || d.taxas_automaticas ? null : d.id
    }))
  ].sort((a, b) => b.data - a.data);

  renderLancamentos(lancamentos);
}

function renderLancamentos(lista){
  const body = $('tabela-financeiro-body');
  const empty = $('financeiro-empty');
  body.innerHTML = '';

  if(lista.length === 0){
    empty.classList.remove('hidden');
    return;
  }
  empty.classList.add('hidden');

  lista.forEach(l => {
    const tr = document.createElement('tr');
    const dataFormatada = l.data.toLocaleDateString('pt-BR');
    const sinalClasse = l.tipo === 'entrada' ? 'valor-entrada' : 'valor-despesa';
    const sinal = l.tipo === 'entrada' ? '+ ' : '- ';
    tr.innerHTML = `
      <td>${dataFormatada}</td>
      <td>${escapeHtml(l.descricao)}</td>
      <td>${l.tipo === 'entrada' ? 'Entrada' : 'Despesa'}</td>
      <td class="${sinalClasse}">${sinal}${formatarReais(l.valor)}</td>
      <td style="text-align:right;">${l.id ? `<button class="link-btn" data-id="${l.id}">Remover</button>` : ''}</td>
    `;
    if(l.id){
      tr.querySelector('.link-btn').addEventListener('click', () => removerDespesa(l.id));
    }
    body.appendChild(tr);
  });
}

async function removerDespesa(id){
  const { error } = await supabase.from('despesas').delete().eq('id', id);
  if(error){
    alert('Erro ao remover despesa: ' + error.message);
    return;
  }
  carregarFinanceiro();
}

async function abrirModalDespesa(){
  finSelecionarAba('pagar');
  if(!cpEmpresa) await cpCarregar();
  cpNova();
}

function fecharModalDespesa(){
  $('modal-despesa').classList.add('hidden');
}

$('btn-nova-despesa').addEventListener('click', abrirModalDespesa);
$('btn-cancelar-despesa').addEventListener('click', fecharModalDespesa);
$('modal-despesa').addEventListener('click', (e) => {
  if(e.target.id === 'modal-despesa') fecharModalDespesa();
});

$('form-despesa').addEventListener('submit', async (e) => {
  e.preventDefault();

  const payload = {
    descricao: $('despesa-descricao').value.trim(),
    categoria: $('despesa-categoria').value.trim() || null,
    valor: parseFloat($('despesa-valor').value),
    data: $('despesa-data').value,
  };

  const btn = $('btn-salvar-despesa');
  btn.disabled = true;
  btn.textContent = 'Salvando...';

  const { data: perfil } = await supabase
    .from('perfis')
    .select('empresa_id')
    .eq('id', (await supabase.auth.getUser()).data.user.id)
    .single();

  const { error } = await supabase.from('despesas').insert({ ...payload, empresa_id: perfil.empresa_id });

  btn.disabled = false;
  btn.textContent = 'Salvar';

  if(error){
    $('despesa-msg').innerHTML = `<div class="msg error">Erro ao salvar: ${error.message}</div>`;
    return;
  }

  fecharModalDespesa();
  carregarFinanceiro();
});
