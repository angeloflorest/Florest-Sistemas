import { EXPRESS_FORMAS, dinheiroExpress as money, validarEscolhasExpress, comprovanteExpressHtml } from './express-core.js?v=20261221-istambul-senha';

const labels = { mesa: 'Mesa', pedido: 'Pedido', pdv: 'Balcão', aberto: 'Em aberto', aguardando: 'Em preparo', pronto: 'Pronto para retirar', entregue: 'Entregue', cancelado: 'Cancelado', pago: 'Pago', prazo: 'Nota a prazo', parcial: 'Parcialmente pago', pendente: 'A receber', estornado: 'Estornado' };
// Ajustes específicos do Express da Istambul.
const ISTAMBUL_EXPRESS_ID = '370aaa34-ba87-4039-9b65-1998998019a0';
const ISTAMBUL_COMBO_CHOPP_ID = '297d6759-983c-4f80-9021-974f9d87ad28';
const ISTAMBUL_MASSA_ESFIRRA_ID = '6e3ef7c1-4b49-4ad1-9d90-5c261fd349be';
const dateLocal = () => new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().slice(0, 10);
const el = (tag, text, cls) => { const n = document.createElement(tag); if (text != null) n.textContent = text; if (cls) n.className = cls; return n; };
const when = date => new Date(date).toLocaleString('pt-BR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });

export function criarExpress({ supabase, acessoAtual, perguntarCupom, prepararTaxas, abrirProdutos, abrirFiscal, abrirFinanceiro, abrirImpressoras }) {
  const root = document.getElementById('view-express');
  const st = { ctx: null, area: 'pdv', selected: null, detail: null, running: false, epoch: 0, search: '', page: 0, queuePage: 0, timer: null, refreshBusy: false, dialog: null, edits: false, user: null, company: null, pending: null };
  let body, feedback, header;
  const can = key => !!st.ctx?.permissoes?.[key];
  const isIstambul = () => st.ctx?.empresa_id === ISTAMBUL_EXPRESS_ID;
  function notify(error, ok = false) {
    const host = st.dialog?.open ? st.dialog : root;
    let box = host.querySelector('[data-ex-feedback]');
    if (!box) { box = el('div'); box.dataset.exFeedback = ''; box.setAttribute('role', 'alert'); host.append(box); }
    box.className = 'ex-feedback' + (ok ? ' ex-success' : ''); box.textContent = error?.message || String(error || '');
  }
  function button(label, fn, { primary = false, danger = false, key } = {}) {
    const b = el('button', label, 'ex-button' + (primary ? ' primary' : '') + (danger ? ' danger' : '')); b.type = 'button';
    if (key) b.append(el('kbd', key));
    b.onclick = async () => { if (b.disabled) return; b.disabled = true; try { await fn(); } catch (e) { notify(e); } finally { if (b.isConnected) b.disabled = false; } }; return b;
  }
  function field(parent, label, type = 'text', value = '') {
    const wrap = el('label', null, 'ex-field'); wrap.append(el('span', label));
    const input = el(type === 'select' ? 'select' : type === 'textarea' ? 'textarea' : 'input');
    input.setAttribute('aria-label', label);
    if (input.tagName === 'INPUT') input.type = type;
    input.value = value; wrap.append(input); parent.append(wrap); return input;
  }
  function select(parent, label, options, value = '') { const s = field(parent, label, 'select'); for (const [v, text] of options) s.append(new Option(text, v)); s.value = value; if (s.selectedIndex < 0) s.selectedIndex = 0; return s; }
  const actions = parent => { const n = el('div', null, 'ex-actions'); parent.append(n); return n; };
  const panel = (parent, title) => { const n = el('section', null, 'ex-panel'); if (title) n.append(el('h3', title)); parent.append(n); return n; };
  function closeDialog() { if (st.dialog) { st.dialog.close(); st.dialog.remove(); st.dialog = null; } }
  function dialog(title) { closeDialog(); const d = el('dialog', null, 'ex-dialog'); d.append(el('h2', title)); actions(d).append(button('Fechar', closeDialog, { key: 'ESC' })); document.body.append(d); st.dialog = d; d.addEventListener('cancel', event => { event.preventDefault(); if (!st.pending) closeDialog(); }); d.showModal(); return d; }
  const pendingKey = () => `florest-express-pendente:${st.user}:${st.company}`;
  async function rpc(action, data = {}, key = null) {
    const epoch = st.epoch, user = st.user;
    const { data: result, error } = await supabase.rpc('express_rpc', { p_acao: action, p_dados: data, p_chave: key });
    if (epoch !== st.epoch || acessoAtual().userId !== user) throw Error('A sessão mudou. Abra o Express novamente.');
    if (error) { const err = Error(error.message || 'Não foi possível concluir a operação.'); err.confirmed = /^(?:[A-Z0-9]{5}|PGRST\d+)$/.test(error.code || ''); throw err; }
    return result;
  }
  async function write(action, data = {}) {
    if (st.pending && (st.pending.action !== action || JSON.stringify(st.pending.data) !== JSON.stringify(data))) throw Error('Há uma operação aguardando confirmação. Use Conferir operação antes de continuar.');
    const attempt = st.pending || { action, data, key: crypto.randomUUID() }; st.pending = attempt;
    localStorage.setItem(pendingKey(), JSON.stringify(attempt));
    try { const result = await rpc(attempt.action, attempt.data, attempt.key); st.pending = null; localStorage.removeItem(pendingKey()); return result; }
    catch (error) { if (error.confirmed) { st.pending = null; localStorage.removeItem(pendingKey()); } throw error; }
  }
  async function recover() { if (!st.pending) return; const attempt = st.pending; const result = await write(attempt.action, attempt.data); closeDialog(); await refresh(); if (['finalizar', 'receber'].includes(attempt.action) && result.concluido !== false) await completed(result); else if (attempt.action === 'receber') { await open(result.id); await payment(st.detail); } else notify('Operação confirmada.', true); }
  function shell() {
    root.replaceChildren(); header = el('header', null, 'ex-head'); const title = el('div'); title.append(el('h2', 'Express')); header.append(title); root.append(header);
    const nav = el('nav', null, 'ex-nav'); nav.setAttribute('aria-label', 'Express');
    for (const [id, text] of [['mesas', 'Mesas'], ['pedidos', 'Pedidos'], ['pdv', 'Atendimentos'], ['produtos', 'Produtos'], ['caixa', 'Caixa'], ['historico', 'Histórico'], ['configuracoes', 'Configurações']]) {
      if (['caixa', 'historico'].includes(id) && !can('caixa') || ['produtos', 'configuracoes'].includes(id) && !can('configurar')) continue;
      const b = button(text, () => change(id)); b.dataset.area = id; nav.append(b);
    }
    root.append(nav); feedback = el('div', null, 'ex-feedback'); feedback.dataset.exFeedback = ''; feedback.setAttribute('role', 'alert'); root.append(feedback); body = el('div'); root.append(body); renderStatus();
  }
  function renderStatus() {
    if (!header) return; header.querySelectorAll('[data-status]').forEach(n => n.remove());
    const bar = el('div', null, 'ex-toolbar'); bar.dataset.status = '';
    bar.append(el('span', st.ctx.caixa ? `Caixa #${st.ctx.caixa.numero} aberto` : 'Caixa fechado', 'ex-badge'));
    bar.append(button('Atualizar', refresh));
    if (st.pending) bar.append(button('Conferir operação', recover, { primary: true }));
    header.append(bar);
  }
  async function change(area) { closeDialog(); if (area === 'pdv' && st.detail?.origem !== 'pdv') { st.selected = null; st.detail = null; } st.area = area; st.page = st.queuePage = 0; st.search = ''; feedback.textContent = ''; await render(); }
  async function refresh() {
    if (st.refreshBusy) return; st.refreshBusy = true;
    try {
      st.ctx = await rpc('contexto');
      if (st.selected) { st.detail = await rpc('detalhe', { id: st.selected }); if (['entregue', 'cancelado'].includes(st.detail.estado)) { st.detail = null; st.selected = null; } }
      renderStatus();
      if (!st.dialog?.open) await render();
    } finally { st.refreshBusy = false; }
  }
  async function render() {
    root.querySelectorAll('[data-area]').forEach(b => b.classList.toggle('active', b.dataset.area === st.area)); body.replaceChildren();
    if (st.area === 'pdv') await renderSale();
    else if (st.area === 'mesas') await renderTables();
    else if (st.area === 'pedidos') await renderOrders();
    else if (st.area === 'caixa') await renderCash();
    else if (st.area === 'historico') await renderHistory();
    else if (st.area === 'produtos') await renderProducts();
    else renderSettings();
  }
  async function newOrder(origin = 'pdv', table = null) {
    if (!can('lancar')) throw Error('Você não tem permissão para abrir atendimentos.');
    if (!st.ctx.caixa) { if (can('caixa')) await change('caixa'); throw Error('Abra o caixa Express antes de iniciar.'); }
    let data = { origem: origin, ...(table ? { mesa: table } : {}) };
    if (origin === 'pedido') {
      const d = dialog('Novo pedido'), customer = field(d, 'Nome do cliente'), mode = select(d, 'Atendimento', [['retirada', 'Retirada'], ['entrega', 'Delivery']]), address = field(d, 'Endereço para delivery', 'textarea');
      actions(d).append(button('Abrir pedido', async () => { if (mode.value === 'entrega' && address.value.trim().length < 5) throw Error('Informe o endereço de entrega.'); const r = await write('abrir', { ...data, cliente_nome: customer.value.trim(), modalidade: mode.value, endereco: address.value.trim() }); closeDialog(); await open(r.id); }, { primary: true })); return;
    }
    if (origin === 'mesa' && isIstambul()) {
      const d = dialog(`Abrir mesa ${table}`), customer = field(d, 'Nome da pessoa');
      customer.maxLength = 150;
      const confirm = button('Abrir mesa', async () => {
        const name = customer.value.trim();
        if (!name) throw Error('Informe o nome da pessoa.');
        const r = await write('abrir', { ...data, cliente_nome: name });
        closeDialog(); await open(r.id);
      }, { primary: true });
      customer.addEventListener('keydown', event => { if (event.key === 'Enter') { event.preventDefault(); confirm.click(); } });
      actions(d).append(confirm);
      customer.focus();
      return;
    }
    const r = await write('abrir', data); await open(r.id); document.getElementById('ex-busca-produto')?.focus();
  }
  async function open(id) { st.selected = id; st.detail = await rpc('detalhe', { id }); st.area = 'pdv'; st.search=''; st.page = 0; await render(); root.querySelector('#ex-busca-produto')?.focus(); }
  async function saveItems(items) {
    const a = st.detail; if (!a || a.estado !== 'aberto') throw Error('Selecione um atendimento aberto.');
    await write('lancar', { id: a.id, versao: a.versao, itens: items }); st.detail = await rpc('detalhe', { id: a.id });
  }
  async function renderSale() {
    const toolbar = actions(body);
    if (!st.detail) {
      if (can('lancar')) toolbar.append(button('Novo atendimento', () => newOrder(), { primary: true, key: 'F2' }));
      if (!st.ctx.caixa) { panel(body).append(el('p', 'Abra o caixa Express para vender.')); if (can('caixa')) toolbar.append(button('Abrir caixa', () => change('caixa'))); }
      await renderQueue(body, 'pdv'); return;
    }
    toolbar.append(button('Voltar aos atendimentos', async () => { st.selected = null; st.detail = null; await render(); }));
    if (st.detail.origem === 'mesa') toolbar.append(button('Voltar às mesas', () => change('mesas')));
    if (st.detail.origem === 'pedido') toolbar.append(button('Voltar aos pedidos', () => change('pedidos')));
    if (st.detail.estado !== 'aberto') {
      const detail = panel(body, st.detail.senha != null ? 'Senha ' + st.detail.senha : 'Detalhes do atendimento'); renderCart(detail); return;
    }
    const layout = el('div', null, 'ex-layout'); body.append(layout); const catalog = panel(layout, 'Escolha os produtos'), cart = panel(layout, 'Atendimento atual'); cart.classList.add('ex-cart');
    const tools = el('div', null, 'ex-toolbar'); catalog.append(tools);
    const search = field(tools, 'Buscar produto · F4', 'search', st.search);
    search.id = 'ex-busca-produto';
    search.placeholder = 'Digite o nome do produto';
    search.autocomplete = 'off';
    const hint = el('small', '', 'ex-muted');
    hint.setAttribute('role', 'status');
    const products = el('div', null, 'ex-search-results'), paging = el('div', null, 'ex-actions');
    catalog.append(hint, products, paging);
    let timer, request = 0, index = -1, waiting = false, enter = false, opening = false;
    const buttons = () => [...products.querySelectorAll('button')];
    function highlight(next) {
      const list = buttons();
      if (!list.length) return;
      index = Math.max(0, Math.min(next, list.length - 1));
      list.forEach((b,i) => {
        b.style.boxShadow = i === index ? 'inset 4px 0 #efb500' : '';
        b.style.backgroundColor = i === index ? '#fff7d6' : '';
      });
      list[index].scrollIntoView({block:'nearest'});
    }
    function reset() {
      clearTimeout(timer); request++; index = -1; waiting = false; enter = false;
      products.replaceChildren(); paging.replaceChildren();
    }
    function idle() {
      hint.textContent = 'Pesquise por uma ou mais palavras, em qualquer ordem.';
    }
    async function load() {
      if (!products.isConnected || !st.running) return;
      const seq = ++request;
      waiting = true; hint.textContent = 'Buscando…';
      const current = () => seq === request && products.isConnected && st.running && !root.classList.contains('hidden');
      try {
        const result = await rpc('catalogo', {modo:'rapido', busca:st.search.trim(), offset:st.page*24});
        if (!current()) return;
        products.replaceChildren(); paging.replaceChildren(); index = -1;
        for (const p of result.itens.slice(0,24)) {
          const b = button('', async () => {
            if (opening || !current()) return;
            opening = true;
            try { await customize(p); } finally { opening = false; }
          });
          b.classList.add('ex-product');
          const detail = [ p.tipo==='combo'?'Montar combo':p.tipo==='prato'?'Personalizar prato':'Unidade: '+(p.unidade_comercial||'UN')].filter(Boolean).join(' · ');
          b.append(el('strong',p.nome),el('span',detail,'ex-muted'),el('span',money(p.preco_venda),'ex-money'));
          b.disabled = !can('lancar') || !st.ctx.caixa;
          products.append(b);
        }
        const size = buttons().length;
        hint.textContent = size ? (st.page*24+1)+'–'+(st.page*24+size)+' · ↑ ↓ navegar · Enter abrir · Esc limpar' : 'Nenhum produto encontrado. Tente outra palavra.';
        function move(step) { reset(); st.page+=step; search.focus(); return load(); }
        if (st.page) paging.append(button('Anterior',()=>move(-1)));
        if (result.itens.length>24) paging.append(button('Mais produtos',()=>move(1)));
        if (size && document.activeElement===search) highlight(0);
        if (enter && size === 1 && document.activeElement===search && !st.dialog?.open) buttons()[0].click();
      } catch (err) { if(current()){ hint.textContent='Não foi possível pesquisar. Tente novamente.'; notify(err); } }
      finally { if(seq===request){ waiting=false; enter=false; } }
    }
    search.oninput = () => {
      reset(); st.search=search.value; st.page=0;
      if(!st.search.trim()) return idle();
      waiting=true; hint.textContent='Buscando…'; timer=setTimeout(load,140);
    };
    search.onkeydown = ev => {
      if(ev.isComposing || ev.key==='Tab')return;
      if(ev.key==='Escape'){ev.preventDefault(); search.value='';search.oninput();return;}
      if(ev.key==='ArrowDown'||ev.key==='ArrowUp'){ev.preventDefault();highlight(index+(ev.key==='ArrowDown'?1:-1));return;}
      if(ev.key==='Enter'){
        ev.preventDefault(); if(ev.repeat||opening)return;
        if(waiting)enter=true;else buttons()[Math.max(0,index)]?.click();
      }
    };
    renderCart(cart);
    if(st.search.trim())await load();else idle();

  }
  function renderCart(cart) {
    const a = st.detail;
    if (!a) { cart.append(el('p', 'Escolha um produto para começar.', 'ex-empty')); return; }
    if (a.senha != null) cart.append(el('div', 'Senha ' + a.senha, 'ex-password'));
    cart.append(el('span', a.origem === 'mesa' ? `Mesa ${a.mesa}${isIstambul() && a.cliente_nome ? ' · ' + a.cliente_nome : ''}` : a.origem === 'pedido' ? `${a.modalidade === 'entrega' ? 'Delivery' : 'Retirada'} · ${a.cliente_nome}` : 'Venda de balcão', 'ex-badge'));
    for (const item of a.itens) {
      const row = el('div', null, 'ex-cart-line'); row.append(el('strong', `${item.quantidade} × ${item.nome}`));
      for (const c of item.componentes || []) row.append(el('div', `${c.tipo === 'acrescimo' ? '+ ' : ''}${c.quantidade} × ${c.nome}`, 'ex-note'));
      if (item.observacao) row.append(el('div', item.observacao, 'ex-note'));
      const line = actions(row); line.append(el('strong', money(item.subtotal)));
      if (a.estado === 'aberto' && can('lancar')) { line.append(button('Editar', () => customize({ id: item.produto_id }, item)), button('Remover', async () => { if (!confirm(`Remover ${item.nome}?`)) return; await saveItems(a.itens.filter(x => x.id !== item.id).map(x => x.solicitacao)); await render(); })); }
      cart.append(row);
    }
    cart.append(el('div', money(a.total), 'ex-total')); const controls = actions(cart);
    if (a.estado === 'aberto' && can('caixa')) { const pay = button('Receber', () => payment(a), { primary: true, key: 'F8' }); pay.disabled = a.total <= 0; controls.append(pay); }
    if (a.estado !== 'aberto') { if (can('caixa')) controls.append(button('Comprovante', () => receipt(a.id))); if (can('lancar') && ['aguardando', 'pronto'].includes(a.estado)) controls.append(button('Entregue', () => deliver(a), { primary: true })); }
    if (can('cancelar') && !['entregue', 'cancelado'].includes(a.estado)) controls.append(button(a.venda_id ? 'Cancelar venda' : 'Cancelar atendimento', () => cancel(a), { danger: true }));
  }
  async function customize(p, existing = null) {
    if (st.detail && st.detail.estado !== 'aberto') { st.selected = null; st.detail = null; }
    const recipe = await rpc('produto', { id: p.id }), d = dialog(recipe.nome), form = el('div'); d.append(form);
    const qty = field(form, recipe.tipo === 'combo' ? 'Quantidade de combos' : 'Quantidade', 'number', existing?.quantidade || 1); qty.min = '1'; qty.max = '9999'; qty.step = '1';
    const choices = {}, extras = {}, previous = existing?.solicitacao;
    const fixedChopp = isIstambul() && recipe.id === ISTAMBUL_COMBO_CHOPP_ID &&
      recipe.tipo === 'combo' && Number(recipe.quantidade_combo) === 3 && recipe.componentes?.length === 1 &&
      Number(recipe.componentes[0].minimo) === 3 && Number(recipe.componentes[0].maximo) === 3;
    for (const component of recipe.componentes || []) choices[component.produto_id] = fixedChopp ? 3 : previous?.escolhas?.find(c => c.produto_id === component.produto_id)?.quantidade ?? (recipe.tipo === 'prato' ? component.padrao || 0 : 0);
    for (const component of recipe.acrescimos || []) extras[component.produto_id] = previous?.extras?.find(c => c.produto_id === component.produto_id)?.quantidade || 0;
    const counter = el('h3'); form.append(counter); let confirmButton, receiveAfterAdd = false;
    const selectedCount = () => Object.values(choices).reduce((sum, n) => sum + Number(n), 0);
    const comboFull = () => recipe.tipo === 'combo' && selectedCount() >= Number(recipe.quantidade_combo);
    function update() {
      const count = selectedCount(); counter.textContent = fixedChopp ? '3 chopps incluídos por combo' : recipe.tipo === 'combo' ? `${count} / ${recipe.quantidade_combo} selecionados` : 'Composição';
      try { const { totalUnitario } = validarEscolhasExpress(recipe, choices, extras); total.textContent = money(totalUnitario * Number(qty.value)); if (confirmButton) confirmButton.disabled = false; }
      catch (e) { total.textContent = money((Number(recipe.preco_venda) + (recipe.acrescimos || []).reduce((sum, c) => sum + Number(c.preco) * (extras[c.produto_id] || 0), 0)) * Number(qty.value)); if (confirmButton) confirmButton.disabled = true; }
      form.querySelectorAll('[data-increase]').forEach(b => { const c = recipe.componentes.find(x => x.produto_id === b.dataset.increase); b.disabled = choices[c.produto_id] >= c.maximo || comboFull(); });
    }
    function stepper(c, state, isExtra) {
      const row = el('div', null, 'ex-counters'); const title = el('div'); title.append(el('strong', c.nome)); if (isExtra) title.append(el('div', '+ ' + money(c.preco), 'ex-muted')); row.append(title);
      const controls = el('div', null, 'ex-stepper'), output = el('output', state[c.produto_id]);
      const dec = button('−', () => { state[c.produto_id] = Math.max(isExtra ? 0 : Number(c.minimo || 0), state[c.produto_id] - 1); output.value = state[c.produto_id]; update(); }); dec.setAttribute('aria-label', 'Diminuir ' + c.nome);
      // O contador controla o bloqueio, inclusive após o último clique.
      const inc = el('button', '+', 'ex-button');
      inc.type = 'button';
      inc.onclick = () => {
        if (!isExtra && comboFull()) return update();
        state[c.produto_id] = Math.min(Number(c.maximo), Number(state[c.produto_id]) + 1);
        output.value = state[c.produto_id];
        update();
      };
      inc.setAttribute('aria-label', 'Aumentar ' + c.nome); if (!isExtra) inc.dataset.increase = c.produto_id;
      controls.append(dec, output, inc); row.append(controls); form.append(row);
    }
    if (!fixedChopp) for (const c of recipe.componentes || []) {
      if (!(isIstambul() && c.produto_id === ISTAMBUL_MASSA_ESFIRRA_ID && Number(c.minimo) === 1 && Number(c.maximo) === 1)) stepper(c, choices, false);
    }
    if (recipe.acrescimos?.length) form.append(el('h3', 'Acréscimos'));
    for (const c of recipe.acrescimos || []) stepper(c, extras, true);
    const observation = field(form, 'Observação', 'textarea', existing?.observacao || ''); observation.maxLength = 500;
    const total = el('div', null, 'ex-total'); form.append(total); qty.oninput = update;
    confirmButton = button(existing ? 'Salvar alteração' : 'Adicionar', async () => {
      validarEscolhasExpress(recipe, choices, extras); if (!Number.isInteger(Number(qty.value)) || Number(qty.value) < 1) throw Error('Informe uma quantidade inteira positiva.');
      if (!st.detail) { const r = await write('abrir', { origem: 'pdv' }); st.selected = r.id; st.detail = await rpc('detalhe', { id: r.id }); }
      const item = { id: existing?.id || crypto.randomUUID(), produto_id: recipe.id, quantidade: Number(qty.value), catalogo_versao: recipe.versao, observacao: observation.value.trim(), escolhas: Object.entries(choices).map(([produto_id, quantidade]) => ({ produto_id, quantidade })), extras: Object.entries(extras).map(([produto_id, quantidade]) => ({ produto_id, quantidade })) };
      const items = st.detail.itens.filter(x => x.id !== existing?.id).map(x => x.solicitacao); items.push(item); await saveItems(items); closeDialog(); st.search=''; st.page=0; await render(); if (receiveAfterAdd) await payment(st.detail); else root.querySelector('#ex-busca-produto')?.focus();
    }, { primary: true }); const addControls = actions(form); addControls.append(confirmButton);
    if (can('caixa')) addControls.append(button('Adicionar e receber', async () => { receiveAfterAdd = true; try { await confirmButton.onclick(); } finally { receiveAfterAdd = false; } }, { primary: true }));
    update();
  }
  async function renderTables() {
    const tables = await rpc('mesas'), grid = el('div', null, 'ex-grid'); body.append(grid);
    const istambul = isIstambul();
    if (tables.length > 6 || (istambul && tables.length > 0)) {
      const find=field(body,'Localizar mesa · F4','search');
      find.placeholder=istambul ? 'Número da mesa ou nome' : 'Número da mesa';
      body.insertBefore(find.parentElement,grid);
      const empty=el('p','Mesa não encontrada.','ex-empty'); empty.hidden=true; body.append(empty);
      find.oninput=()=>{
        let matches=0;
        const term = find.value.trim();
        const normalize = value => value.normalize('NFD').replace(/\p{M}/gu, '').toLocaleLowerCase('pt-BR');
        [...grid.children].forEach((card,i)=>{
          const visible=String(tables[i].numero).startsWith(term)
            || (istambul && normalize(tables[i].cliente_nome || '').includes(normalize(term)));
          card.style.display=visible?'':'none'; if(visible)matches++;
        });
        empty.hidden=matches>0;
      };
    }
    for (const t of tables) {
      const inUse = Boolean(t.id);
      const b = button('', () => inUse ? open(t.id) : newOrder('mesa', t.numero), { primary: istambul && inUse });
      b.classList.add('ex-product');
      b.append(el('strong', `Mesa ${t.numero}`), el('span', inUse ? labels[t.estado] : 'Disponível', 'ex-badge'));
      if (istambul && inUse && t.cliente_nome) b.append(el('strong', t.cliente_nome, 'ex-note'));
      b.append(el('b', inUse ? money(t.total) : 'Abrir mesa'));
      grid.append(b);
    }
    if (!tables.length) body.append(el('p', 'Configure a quantidade de mesas em Configurações.', 'ex-empty'));
  }
  async function renderOrders() { const tools = actions(body); if (can('lancar')) tools.append(button('Novo pedido', () => newOrder('pedido'), { primary: true })); await renderQueue(body, 'pedido'); }
  async function renderQueue(parent, origin) {
    const head = el('div', null, 'ex-head'); head.append(el('h3', origin === 'pdv' ? 'Pedidos em preparo e aguardando retirada' : 'Delivery e retirada')); parent.append(head);
    const search = field(head, 'Buscar senha, atendimento ou cliente', 'search'); let timer, seq=0;
    const grid = el('div', null, 'ex-grid ex-queue-grid'), paging = actions(parent); parent.append(grid, paging);
    async function load() {
      const token=++seq; const list = await rpc('fila', { origem: origin, busca: search.value, offset: st.queuePage * 24 }); if (token!==seq || !grid.isConnected) return; grid.replaceChildren(); paging.replaceChildren();
      for (const a of list.itens.slice(0, 24)) {
        const card = el('article', null, 'ex-ticket ex-order-card');
        const top = el('div', null, 'ex-order-password');
        const idLabel = el('div');
        if (a.senha != null) idLabel.append(el('small','Senha '),el('strong',a.senha));
        else idLabel.append(el('strong', 'Atend. ' + (a.ordem ?? '')));
        const info = el('div');
        info.append(el('b',money(a.total)),el('small',when(a.criado_em)));
        top.append(idLabel,info); card.append(top);
        if (a.cliente_nome) card.append(el('strong', a.cliente_nome));
        const lines = a.linhas_pedido || (a.produtos || '').split(' · ').filter(Boolean).map(nome=>({nome}));
        const products = el('ul',null,'ex-order-products');
        products.setAttribute('aria-label','Produtos do pedido');
        for (const item of lines) {
          const line = el('li');
          if(item.quantidade != null) line.append(el('b',Number(item.quantidade).toLocaleString('pt-BR')+'×'));
          line.append(el('span',item.nome)); products.append(line);
        }
        if (!lines.length) products.append(el('li','Sem produtos'));
        card.append(products);
        const footer = el('div', null, 'ex-order-footer');
        footer.append(el('span',labels[a.estado]+' · '+labels[a.financeiro], 'ex-badge'+(a.estado==='pronto'?' ready':'')), button('Detalhes',()=>open(a.id)));
        card.append(footer);
        const controls = actions(card);
        if (can('lancar') && a.estado === 'aguardando') controls.append(button('Pedido pronto', async () => { await write('pronto', { id: a.id }); await refresh(); }));
        if (can('lancar') && ['aguardando', 'pronto'].includes(a.estado)) controls.append(button('Entregue', () => deliver(a), { primary: true }));
        grid.append(card);
      }
      if (!list.itens.length) grid.append(el('p', 'Nenhum atendimento pendente.', 'ex-empty'));
      if (st.queuePage) paging.append(button('Anterior', () => { st.queuePage--; return load(); }));
      if (list.itens.length > 24) paging.append(button('Mais atendimentos', () => { st.queuePage++; return load(); }));
    }
    search.oninput = () => { seq++; clearTimeout(timer); grid.replaceChildren(); paging.replaceChildren(); st.queuePage = 0; timer = setTimeout(() => load().catch(notify), 160); }; await load();
  }
  async function deliver(a) { await write('entregar', { id: a.id }); if (st.selected === a.id) { st.selected = null; st.detail = null; } await refresh(); }
  async function cancel(a) {
    const d = dialog(a.venda_id ? 'Cancelar venda' : 'Cancelar atendimento'), reason = field(d, 'Motivo do cancelamento', 'textarea'); reason.maxLength = 300;
    if (a.venda_id) d.append(el('p','Todos os itens baixados nesta venda voltarão ao estoque automaticamente.'));
    if (a.venda_id || Number(a.saldo_express?.pago) > 0) d.append(el('p','Confirme a devolução do valor ao cliente antes de concluir.','ex-muted'));
    actions(d).append(button('Confirmar cancelamento', async () => { await write('cancelar', { id: a.id, motivo: reason.value.trim(), devolver_estoque: true }); closeDialog(); st.selected = null; st.detail = null; await refresh(); }, { danger: true }));
  }
  async function payment(a) {
    if (!st.ctx.caixa) throw Error('Abra o caixa Express para receber.');
    a = await rpc('detalhe', { id: a.id }); st.detail = a;
    if (a.estado !== 'aberto') throw Error('Este atendimento já foi recebido.');
    const f = a.saldo_express, paid = Number(f.pago), d = dialog(a.senha != null ? 'Receber · Senha ' + a.senha : 'Receber pagamento'); d.classList.add('ex-bar-payment');
    const summary = el('div', null, 'bar-saldo-resumo bar-saldo-resumo-vertical'); d.append(summary);
    const totals = {};
    for (const [key, label] of [['subtotal', 'Total consumido'], ['pago', 'Já pago'], ['saldo', 'Falta pagar']]) {
      const row = el('div', label, 'bar-saldo-resumo-item' + (key === 'saldo' ? ' bar-saldo-resumo-destaque' : '')); totals[key] = el('strong'); row.append(totals[key]); summary.append(row);
    }
    const history = panel(d, 'Recebimentos individuais');
    for (const r of f.recebimentos || []) {
      const row = el('div', null, 'ex-received-row'); row.append(el('span', `${when(r.criado_em)} · ${money(r.valor)} · ${r.formas.map(x => x.forma_pagamento).join(' + ')}${r.estornado ? ' · Estornado' : ''}`));
      if (!r.estornado && can('cancelar')) row.append(button('Estornar', async () => { const reason = prompt('Motivo do estorno:'); if (reason === null) return; await write('estornar', { id: a.id, recebimento_id: r.id, motivo: reason }); await payment(a); })); history.append(row);
    }
    if (!(f.recebimentos || []).length) history.append(el('p', 'Nenhum recebimento registrado.', 'ex-muted'));
    d.append(el('h3', 'Receber pagamento'));
    const amount = field(d, 'Valor a receber agora (R$)', 'number', Math.max(0, Number(a.total) - paid).toFixed(2)); amount.min = '.01'; amount.step = '.01';
    d.append(el('p', 'Informe o valor e clique na forma para receber. O saldo restante continua aberto.', 'ex-muted'));
    d.append(el('h3', 'Forma de pagamento — clique para receber'));
    const cards = el('div', null, 'bar-forma-cards'); d.append(cards);
    const clientDetails = el('details', null, 'ex-payment-client'); clientDetails.append(el('summary', 'Cliente e CPF (opcional)')); d.append(clientDetails);
    const find = field(clientDetails, 'Pesquisar cliente', 'search'), client = select(clientDetails, 'Cliente', [['', 'Consumidor não identificado']]), cpf = field(clientDetails, 'CPF na nota (opcional)'); cpf.inputMode = 'numeric';
    let timer, request = 0;
    async function loadClients() { const n = ++request, rows = await rpc('clientes', { busca: find.value }); if (!client.isConnected || request !== n) return; const old = client.value; client.replaceChildren(new Option('Consumidor não identificado', ''), ...rows.map(c => new Option(c.nome, c.id))); client.value = old; }
    find.oninput = () => { request++; clearTimeout(timer); timer = setTimeout(() => loadClients().catch(notify), 160); };
    const advanced = el('details', null, 'ex-payment-adjustments'); advanced.append(el('summary', 'Ajustes da conta — desconto, acréscimo, taxa de serviço')); d.append(advanced);
    const fields = el('div', null, 'ex-adjustment-fields'); advanced.append(fields);
    const discount = field(fields, 'Desconto (R$)', 'number', f.desconto), extra = field(fields, 'Acréscimo (R$)', 'number', f.acrescimo), service = field(fields, 'Taxa de serviço (R$)', 'number', f.servico);
    for (const input of [discount, extra, service]) { input.min = '0'; input.step = '.01'; }
    function values() { return { desconto: Number(discount.value), acrescimo: Number(extra.value), servico: Number(service.value) }; }
    function balance() { const v = values(); return Math.round((Number(f.subtotal) - v.desconto + v.acrescimo + v.servico - paid) * 100) / 100; }
    function update() { totals.subtotal.textContent = money(f.subtotal); totals.pago.textContent = money(paid); totals.saldo.textContent = money(balance()); amount.value = Math.max(0, balance()).toFixed(2); }
    for (const input of [discount, extra, service]) input.oninput = update; update();
    let receiving = false;
    async function receive(form, prazo = false) {
      if (receiving) return;
      if (prazo && !client.value) { clientDetails.open = true; client.focus(); throw Error('Selecione o cliente da nota a prazo.'); }
      const v = Number(amount.value);
      if (!prazo && (!Number.isFinite(v) || v <= 0 || v > balance())) throw Error('Informe um valor positivo até o saldo em aberto.');
      receiving = true; cards.querySelectorAll('button').forEach(b => b.disabled = true);
      try {
        let payments = prazo ? [] : [{ forma_pagamento: form, valor: v }];
        if (payments.length && prepararTaxas) payments = await prepararTaxas(payments);
        const result = await write('receber', { id: a.id, versao: a.versao, ...values(), cliente_id: client.value || null, prazo, cpf: cpf.value, pagamentos: payments });
        st.detail = await rpc('detalhe', { id: a.id });
        if (result.concluido) { closeDialog(); st.selected = null; st.detail = null; await refresh(); await completed(result); }
        else { await payment(st.detail); notify('Recebimento registrado. Receba o saldo restante na forma desejada.', true); }
      } finally { receiving = false; cards.querySelectorAll('button').forEach(b => b.disabled = false); }
    }
    function receiveCash() {
      const due = Number(amount.value), cents = Math.round(due * 100);
      if (!Number.isSafeInteger(cents) || cents <= 0 || due !== cents / 100 || due > balance()) {
        throw Error('Informe um valor positivo até o saldo em aberto, com até duas casas decimais.');
      }
      const original = [...d.childNodes];
      const tender = el('section');
      tender.append(el('h2', 'Receber em dinheiro'), el('p', 'Valor a receber: ' + money(due)));
      const given = field(tender, 'Valor entregue (R$)'); given.inputMode = 'decimal'; given.autocomplete = 'off';
      const status = el('p', 'Troco: ' + money(0), 'ex-total'); status.setAttribute('aria-live', 'polite'); tender.append(status);
      const tenderedCents = () => {
        const raw = given.value.trim();
        // Aceita ponto ou vírgula decimal, sem arredondar valores digitados.
        if (!/^\d+(?:[.,]\d{1,2})?$/.test(raw)) return null;
        const [whole, fraction = ''] = raw.replace(',', '.').split('.');
        const value = Number(whole) * 100 + Number(fraction.padEnd(2, '0'));
        return Number.isSafeInteger(value) ? value : null;
      };
      const confirm = button('Confirmar recebimento', async () => {
        const received = tenderedCents();
        if (received === null || received < cents || !d.open || st.dialog !== d) return;
        given.disabled = back.disabled = true;
        // Só a parcela da venda entra no caixa. O excedente é devolvido ao cliente.
        try { await receive('Dinheiro'); } finally { given.disabled = back.disabled = false; }
      }, { primary: true });
      const back = button('Voltar', () => {
        d.replaceChildren(...original);
        const cashCard = cards.querySelector('button');
        cashCard.disabled = false;
        cashCard.focus();
      });
      const updateChange = () => {
        const received = tenderedCents();
        confirm.disabled = received === null || received < cents;
        status.textContent = received !== null && received < cents ? 'Faltam: ' + money((cents - received) / 100) : 'Troco: ' + money(received === null ? 0 : (received - cents) / 100);
      };
      actions(tender).append(confirm, back);
      given.oninput = updateChange;
      given.addEventListener('keydown', event => { if (event.key === 'Enter') { event.preventDefault(); confirm.click(); } });
      d.replaceChildren(tender);
      updateChange(); given.focus();
    }
    for (const [form, label] of [['Dinheiro','DINHEIRO'], ['Pix','PIX'], ['Cartão de Débito','DÉBITO'], ['Cartão de Crédito','CRÉDITO']]) { const b = button(label, () => form === 'Dinheiro' && isIstambul() ? receiveCash() : receive(form)); b.className = 'bar-forma-card'; cards.append(b); }
    const creditPanel = panel(d, 'Nota a Prazo — Cliente'); creditPanel.hidden = true; creditPanel.classList.add('ex-credit-panel');
    creditPanel.append(el('p', 'O saldo restante será lançado em Contas a Receber. Os pagamentos anteriores serão preservados. Vencimento: dia 1º do mês seguinte.'));
    actions(creditPanel).append(button('Confirmar Nota a Prazo', () => receive(null, true), { primary: true }), button('Voltar', () => creditPanel.hidden = true));
    const credit = button('NOTA A PRAZO — CLIENTE', async () => { creditPanel.hidden = false; clientDetails.open = true; await loadClients(); client.focus(); }); credit.className = 'bar-forma-card ex-credit-card'; cards.append(credit);
    await loadClients();
  }
  async function completed(result) {
    const manual = isIstambul();
    let comprovantes = null, naoFiscal = false;
    const fiscalOptions = { chave: 'express:' + result.venda_id, vendaId: result.venda_id, numeroVenda: result.numero_venda, detalhe: result.senha != null ? 'Express · SENHA ' + result.senha : 'Express · venda registrada', imprimirComprovante: () => receipt(result.id) };
    const show = () => {
      const d = dialog('Pagamento registrado');
      if (result.senha != null) d.append(el('div', 'SENHA ' + result.senha, 'ex-password ex-completed-password'));
      d.append(el('p', 'O pedido está na fila de preparo. Ao entregar ao cliente, clique em Entregue.'));
      const fiscalQuestion = panel(d, 'Deseja emitir cupom fiscal?');
      if (naoFiscal) fiscalQuestion.append(el('p', 'Venda sem emissão de cupom fiscal.'));
      else actions(fiscalQuestion).append(button('Sim, emitir cupom fiscal', () => { closeDialog(); perguntarCupom({ ...fiscalOptions, aoFechar: show }); }, { primary: true }), button('Não, continuar sem emitir', manual ? () => { naoFiscal = true; show(); } : closeDialog));
      if (manual) {
        const choice = panel(d, 'Comprovantes não fiscais');
        const status = el('p', '');
        status.setAttribute('role', 'status');
        choice.append(status);
        const controls = actions(choice);
        const decided = () => {
          status.textContent = comprovantes === 'impressos' ? 'Duas vias enviadas à impressora Caixa.' :
            comprovantes === 'sem_impressao' ? 'Venda sem impressão dos comprovantes.' :
            'Imprimir as vias do cliente e do estabelecimento?';
          controls.classList.toggle('hidden', comprovantes !== null);
        };
        const print = button('Imprimir as duas vias', async () => {
          skip.disabled = true;
          try { await printCopies(result.id, false, true); comprovantes = 'impressos'; decided(); }
          finally { skip.disabled = false; }
        }, { primary: true });
        const skip = button('Não imprimir', () => { comprovantes = 'sem_impressao'; decided(); });
        controls.append(print, skip);
        decided();
        actions(d).append(button('Voltar aos atendimentos', closeDialog));
      } else actions(d).append(button('Reimprimir duas vias', () => receipt(result.id), { primary: true }), button('Voltar aos atendimentos', closeDialog));
    };
    show();
    if (manual) return;
    try { await printCopies(result.id); } catch (error) { notify('Pagamento registrado. Impressão pendente: ' + (error.message || error)); }
  }
  async function printCopies(id, reprint = false, manual = false) {
    const storage = `florest-express-impressao:${st.user}:${st.company}:${id}`;
    let key = !reprint && localStorage.getItem(storage);
    if (!key) { key = crypto.randomUUID(); if (!reprint) localStorage.setItem(storage, key); }
    const r = await write('imprimir', { id, chave_impressao: key, vias: 2, ...(isIstambul() && (manual || reprint) ? { impressao_manual: true } : {}) });
    if (!r.impressora_configurada) throw Error('Falta configurar a impressora Caixa nas Configurações do ERP.');
    notify('Duas vias com a senha enviadas ao Print Agent.', true);
  }
  async function receipt(id) {
    const data = await rpc('recibo', { id }), d = dialog('Comprovante · Express'), frame = el('iframe', null, 'ex-receipt-preview'); frame.title = 'Comprovante não fiscal'; frame.setAttribute('sandbox', ''); frame.srcdoc = comprovanteExpressHtml({ ...data, vias: 2 }); d.append(frame);
    const controls = actions(d);
    controls.append(button('Imprimir', async () => {
      const printFrame = el('iframe', null, 'ex-print'); printFrame.title = 'Imprimir comprovante';
      await new Promise((resolve, reject) => { printFrame.onload = () => { try { printFrame.contentWindow.focus(); printFrame.contentWindow.print(); resolve(); setTimeout(() => printFrame.remove(), 60000); } catch (e) { printFrame.remove(); reject(e); } }; printFrame.srcdoc = comprovanteExpressHtml({ ...data, vias: 2 }); document.body.append(printFrame); });
    }, { primary: true }), button('Imprimir duas vias no Print Agent', () => printCopies(id, true)));
  }
  async function renderCash() {
    const result = await rpc('caixa'), cx = result.caixa, summary = result.resumo;
    if (!cx) { const box = panel(body, 'Abrir caixa Express'), initial = field(box, 'Fundo inicial em dinheiro', 'number', '0'); initial.min = '0'; initial.step = '.01'; actions(box).append(button('Abrir caixa', async () => { await write('caixa_abrir', { valor: Number(initial.value) }); await refresh(); }, { primary: true })); }
    else {
      const box = panel(body, `Caixa Express #${cx.numero}`); box.append(el('p', `Aberto em ${when(cx.aberto_em)} · ${cx.aberto_por_nome}`, 'ex-muted'));
      box.append(el('div', 'Recebido: ' + money(summary.total_recebido), 'ex-total'));
      for (const f of summary.por_forma || []) box.append(el('p', `${f.forma}: ${money(f.total)}`));
      box.append(el('p', 'Nota a prazo: ' + money(summary.a_prazo)), el('p', `Suprimentos: ${money(summary.suprimentos)} · Sangrias: ${money(summary.sangrias)}`), el('p', 'Despesas pagas: ' + money(summary.saidas_contas_pagar?.total)), el('strong', 'Dinheiro esperado: ' + money(summary.saldo_dinheiro_esperado)));
      const origins = panel(body, 'Vendas por atendimento'); for (const o of summary.por_origem || []) origins.append(el('p', `${labels[o.origem]}: ${money(o.total)}`));
      const controls = actions(box); controls.append(button('Suprimento', () => movement(cx, 'suprimento')), button('Sangria', () => movement(cx, 'sangria')), button('Financeiro / nota a prazo', abrirFinanceiro));
      controls.append(button('Fechar caixa', async () => { const d = dialog('Fechar caixa Express'), count = field(d, 'Dinheiro contado (R$)', 'number', ''); count.min = '0'; count.step = '.01'; const reason = field(d, 'Justificativa de diferença', 'textarea'); d.append(el('p', 'Dinheiro esperado: ' + money(summary.saldo_dinheiro_esperado)));
        actions(d).append(button('Confirmar fechamento', async () => { if (count.value === '') throw Error('Informe o dinheiro contado.'); await write('caixa_fechar', { caixa_id: cx.id, contado: Number(count.value), motivo: reason.value.trim() }); closeDialog(); await refresh(); }, { primary: true })); }));
      if (summary.pendentes) box.append(el('p', `${summary.pendentes} atendimento(s) pendente(s). Conclua as entregas antes de fechar.`, 'ex-feedback'));
      if (result.movimentos.length) { const moves = panel(body, 'Movimentações'); for (const m of result.movimentos) moves.append(el('p', `${when(m.criado_em)} · ${m.tipo} · ${money(m.valor)} · ${m.motivo}`)); }
    }
    const history = el('details'); history.append(el('summary', 'Histórico de caixas')); body.append(history);
    for (const cash of result.historico) if (cash.status === 'fechado') history.append(button(`Caixa #${cash.numero} · ${when(cash.fechado_em)}`, () => { const d = dialog('Fechamento do caixa #' + cash.numero), r = cash.fechamento_resumo; for (const [label, value] of [['Recebido', r.total_recebido], ['Dinheiro esperado', r.saldo_dinheiro_esperado], ['Dinheiro contado', r.dinheiro_contado], ['Diferença', r.diferenca]]) d.append(el('p', `${label}: ${money(value)}`)); for (const f of r.por_forma || []) d.append(el('p', `${f.forma}: ${money(f.total)}`)); if (r.justificativa) d.append(el('p', r.justificativa)); }));
  }
  function movement(cash, type) { const d = dialog(type === 'sangria' ? 'Retirar dinheiro · sangria' : 'Adicionar dinheiro · suprimento'), value = field(d, 'Valor em dinheiro (R$)', 'number'), reason = field(d, 'Motivo'); value.min = '.01'; value.step = '.01'; actions(d).append(button('Confirmar', async () => { await write('movimento', { caixa_id: cash.id, tipo: type, valor: Number(value.value), motivo: reason.value.trim() }); closeDialog(); await refresh(); }, { primary: true })); }
  async function renderHistory() {
    const tools = el('div', null, 'ex-toolbar'); body.append(tools);
    const mode = select(tools,'Buscar por',[['venda','Número da venda'],['senha','Senha'],['valor','Valor total']],'venda');
    const search = field(tools,'Vendas finalizadas','search');
    const rows = el('div', null, 'ex-grid'), paging = actions(body); body.append(rows, paging);
    rows.style.gridTemplateColumns='repeat(auto-fill,minmax(min(100%,305px),1fr))';
    let page = 0,seq=0,timer;
    async function load() {
      const token=++seq, campo=mode.value;
      let busca=search.value.trim();
      if (campo==='valor') {
        busca=busca.replace(/^R\$\s*/i,'');
        if (/^\d{1,3}(\.\d{3})+(,\d{1,2})?$/.test(busca)) busca=busca.replaceAll('.','');
        busca=busca.replace(',','.');
      }
      rows.replaceChildren(); paging.replaceChildren();
      if (busca && !(campo==='valor'?/^\d{1,12}(\.\d{1,2})?$/:/^\d{1,30}$/).test(busca)) {
        rows.append(el('p',campo==='valor'?'Digite um valor como 26,90.':'Digite apenas números.','ex-empty')); return;
      }
      const result=await rpc('historico',{modo:'vendas',campo,busca,offset:page*10});
      if(token!==seq || !rows.isConnected)return;
      for(const a of result.itens.slice(0,10)){
        const card=el('article',null,'ex-ticket');
        const fiscal=({autorizada:'emitido',cancelada:'cancelado',processando:'em processamento',rejeitada:'rejeitado'})[a.cupom] || 'não emitido';
        card.append(el('strong','Venda '+a.numero_venda+(a.senha!=null?' · Senha '+a.senha:'')),el('span',when(a.criado_em)+' · '+money(a.total)),el('span','Cupom fiscal '+fiscal,'ex-badge'));
        function showItems(parent,items){
          for(const it of items || []){
            const row=el('div');
            row.append(el('strong',it.quantidade+' × '+it.nome),el('div',money(it.subtotal),'ex-muted'));
            for(const c of it.componentes || []) row.append(el('div',(c.tipo==='acrescimo'?'+ ':'')+c.quantidade+' × '+c.nome,'ex-note'));
            if(it.observacao) row.append(el('div',it.observacao,'ex-muted'));
            parent.append(row);
          }
        }
        showItems(card,a.itens);
        const controls=actions(card);
        controls.append(button('Detalhes',async()=>{
          const detail=await rpc('detalhe',{id:a.id}), d=dialog('Venda '+a.numero_venda+' · '+money(a.total));
          showItems(d,detail.itens);
          actions(d).append(button('Reimprimir comprovante',()=>receipt(a.id)),button('Consultar Fiscal',abrirFiscal));
        }));
        async function manage(correct){
          const detail=await rpc('detalhe',{id:a.id});
          if(!detail.venda_id || detail.estado==='cancelado') throw Error('Atualize o histórico desta venda.');
          const d=dialog((correct?'Alterar venda ':'Cancelar venda ')+a.numero_venda+' · '+money(a.total));
          d.append(el('p',correct?'Ao confirmar, o ERP cancela a venda original, estorna o valor no caixa e repõe os itens no estoque. Um novo atendimento será aberto com os mesmos itens para edição. Finalize novamente após conferir os valores.':'O ERP estornará o valor no caixa, reporá os itens no estoque e retirará a venda da lista de finalizadas.'));
          d.append(el('p','O ERP não devolve dinheiro ao cliente automaticamente. Confira o pagamento para evitar cobrança em duplicidade.','ex-muted'));
          const reason=field(d,'Motivo obrigatório','textarea'); reason.maxLength=300;
          actions(d).append(button(correct?'Estornar e abrir para edição':'Confirmar cancelamento',async()=>{
            if(reason.value.trim().length<3) throw Error('Informe o motivo com pelo menos 3 caracteres.');
            const result=await write('cancelar',{id:a.id,venda_id:detail.venda_id,versao:detail.versao,historico:true,corrigir:correct,motivo:reason.value.trim(),devolver_estoque:true});
            closeDialog();
            if(correct && result.id) return open(result.id);
            await refresh();
          },{danger:true}));
        }
        if(can('cancelar')){
          if(!st.ctx.caixa || st.ctx.caixa.id!==a.caixa_id) card.append(el('small','Caixa fechado · somente consulta'));
          else if(['autorizada','processando'].includes(a.cupom)) card.append(el('small',a.cupom==='autorizada'?'Cancele a NFC-e no Fiscal antes de alterar.':'Aguarde o processamento fiscal.'));
          else {
            if(can('lancar')) controls.append(button('Alterar',()=>manage(true)));
            controls.append(button('Cancelar venda',()=>manage(false),{danger:true}));
          }
        }
        rows.append(card); }
      if (!result.itens.length) rows.append(el('p', 'Nenhuma venda finalizada encontrada.', 'ex-empty'));
      if (page) paging.append(button('Anterior', () => { page--; return load(); })); if (result.itens.length > 10) paging.append(button('Próxima', () => { page++; return load(); }));
    }
    function resetSearch(){
      search.value=''; search.placeholder={venda:'Ex. 59',senha:'Ex. 801',valor:'Ex. 26,90'}[mode.value];
      search.inputMode=mode.value==='valor'?'decimal':'numeric';
    }
    resetSearch();
    mode.onchange=()=>{resetSearch();search.focus();search.oninput()};
    search.oninput=()=>{seq++;clearTimeout(timer);page=0;rows.replaceChildren();paging.replaceChildren();timer=setTimeout(()=>load().catch(notify),240)};
    tools.append(button('Pesquisar', () => { clearTimeout(timer); page = 0; return load(); }, { primary: true })); await load();
  }
  async function picker(parent, label, initial = null, excludeId = null) {
    const box = el('div', null, 'ex-recipe-picker'), search = field(box, label, 'search'), choice = select(box, 'Produto cadastrado', initial ? [[initial.produto_id, initial.nome]] : [['', 'Selecione um produto']]); parent.append(box); let timer, request = 0;
    const hint = el('small', 'Pesquise e selecione o produto na lista abaixo.', 'ex-muted'); box.append(hint);
    const matches=el('div',null,'ex-actions'); matches.style.gridColumn='1/-1'; box.append(matches);
    search.placeholder='Digite parte do nome';
    async function load() {
      const n = ++request, r = await rpc('catalogo', { modo:'rapido', busca: search.value.trim(), inativos: true });
      if (!choice.isConnected || n !== request) return;
      const old = choice.value, oldText = choice.selectedOptions[0]?.textContent;
      const items = r.itens.filter(p => p.id !== excludeId);
      choice.replaceChildren(new Option('Selecione um produto', ''), ...items.map(p => new Option(p.nome, p.id)));
      // Filtrar a pesquisa não pode apagar silenciosamente uma seleção anterior.
      if (old && !items.some(p => p.id === old)) choice.append(new Option(oldText, old));
      choice.value = old || '';
      matches.replaceChildren();
      if(search.value.trim())for(const p of items.slice(0,4)){
        matches.append(button(p.nome,()=>{
          choice.value=p.id; choice.setCustomValidity(''); search.value='';
          matches.replaceChildren(); hint.textContent='Selecionado: '+p.nome;
        }));
      }
      hint.textContent = items.length ? 'Selecione o produto encontrado na lista.' : 'Nenhum produto encontrado. Tente outro nome.';
    }
    choice.required = true; choice.onchange = () => choice.setCustomValidity('');
    search.oninput = () => { matches.replaceChildren(); request++; clearTimeout(timer); timer = setTimeout(() => load().catch(notify), 160); };
    search.onfocus = () => { if (choice.options.length < 2) load().catch(notify); };
    choice.onfocus = () => { if (choice.options.length < 2) load().catch(notify); };
    return choice;
  }
  async function renderProducts() {
    const tools = actions(body); tools.append(button('Nova composição', async ()=>{
      const d=dialog('Configurar combo ou produto composto');
      const choice=await picker(d,'Escolha a base cadastrada em Produtos do ERP');
      actions(d).append(button('Continuar',()=>{if(choice.reportValidity())return editProduct(choice.value)}));
    })); const search = field(tools, 'Buscar por nome · F4', 'search'), rows = el('div', null, 'ex-grid'); body.append(rows); let timer, page = 0,seq=0; search.id='ex-busca-produto';search.placeholder='Combo ou composto';
    async function load() { const token=++seq; const r = await rpc('catalogo', { modo:'rapido', busca: search.value.trim(), offset: page * 24, somente_compostos:true, inativos: true }); if (token!==seq || !rows.isConnected) return; rows.replaceChildren(); for (const p of r.itens.slice(0, 24)) { const card = el('article', null, 'ex-ticket'); card.append(el('strong', p.nome), el('span', money(p.preco_venda)), el('span', `${p.tipo==="combo"?"Combo":"Composto"} · ${p.express_ativo ? 'Ativo' : 'Inativo'}`, 'ex-badge'), button('Configurar', () => editProduct(p.id))); rows.append(card); } if (!r.itens.length) rows.append(el('p','Nenhum produto encontrado.','ex-empty')); const nav = actions(rows); if (page) nav.append(button('Anterior', () => { page--; return load(); })); if (r.itens.length > 24) nav.append(button('Mais', () => { page++; return load(); })); }
    search.oninput = () => { seq++; rows.replaceChildren(); clearTimeout(timer); page = 0; timer = setTimeout(() => load().catch(notify), 160); }; await load();
  }
  async function editProduct(id) {
    const product = await rpc('produto', { id }), d = dialog('Configurar · ' + product.nome); d.classList.add('ex-product-dialog'); d.append(el('p', 'Preço e tributação: cadastro de Produtos / Fiscal do ERP.', 'ex-muted'));
    const type = select(d, 'Tipo', [['combo', 'Combo personalizável'], ['prato', 'Prato com composição padrão']], product.tipo==='combo'?'combo':'prato'), count = field(d, 'Quantidade de itens do combo', 'number', product.quantidade_combo); count.min = '1'; count.max = '999';
    const active = field(d, 'Disponível no Express', 'checkbox'); active.checked = product.ativo;
    const components = panel(d, 'Componentes / sabores'), extraBox = panel(d, 'Acréscimos'), componentRows = [], extraRows = [];
    async function add(parent, list, value = null, isExtra = false) {
      const row = el('div', null, 'ex-recipe-row'); parent.append(row); const productId = await picker(row, 'Pesquisar produto', value, id), consumption = field(row, 'Consumo por porção', 'number', value?.consumo || 1); consumption.min = '.0001'; consumption.step = '.0001';
      const max = field(row, 'Máximo', 'number', value?.maximo || (isExtra ? 20 : 10)); max.min = '1'; max.max = '999';
      const standard = !isExtra ? field(row, 'Padrão', 'number', value?.padrao || 0) : null, min = !isExtra ? field(row, 'Mínimo', 'number', value?.minimo || 0) : null;
      const price = isExtra ? field(row, 'Preço (R$)', 'number', value?.preco ?? 0) : null; if (price) { price.min = '0'; price.step = '.01'; } if (standard) { standard.min = min.min = '0'; }
      const item = { row, productId, consumption, max, standard, min, price }; list.push(item); row.append(button('Remover', () => { list.splice(list.indexOf(item), 1); row.remove(); }));
    }
    for (const c of product.componentes) await add(components, componentRows, c);
    for (const c of product.acrescimos) await add(extraBox, extraRows, c, true);
    actions(components).append(button('Adicionar componente', () => add(components, componentRows))); actions(extraBox).append(button('Adicionar acréscimo', () => add(extraBox, extraRows, null, true)));
    const value = x => {
      if (!x.productId.value) { x.productId.setCustomValidity('Selecione o produto desta linha ou remova a linha.'); x.productId.reportValidity(); x.productId.focus(); throw Error('Selecione um produto em cada componente e acréscimo antes de salvar.'); }
      for (const control of [x.consumption, x.max, x.standard, x.min, x.price].filter(Boolean)) {
        control.required = true;
        if (!control.reportValidity()) { control.focus(); throw Error('Confira os valores destacados antes de salvar.'); }
      }
      if (x.standard && (Number(x.standard.value) < Number(x.min.value) || Number(x.standard.value) > Number(x.max.value))) { x.standard.focus(); throw Error('A quantidade padrão deve ficar entre o mínimo e o máximo.'); }
      return { produto_id: x.productId.value, consumo: Number(x.consumption.value), maximo: Number(x.max.value), ...(x.price ? { preco: Number(x.price.value) } : { padrao: Number(x.standard.value), minimo: Number(x.min.value) }) };
    };
    const rowsValue = rows => { const result = rows.map(value); if (new Set(result.map(x => x.produto_id)).size !== result.length) throw Error('O mesmo produto foi selecionado mais de uma vez na mesma lista.'); return result; };
    function toggle() { components.hidden = type.value === 'simples'; count.parentElement.hidden = type.value !== 'combo'; } type.onchange = toggle; toggle();
    const footer = el('footer', null, 'ex-product-footer'), message = el('div'); message.dataset.exFeedback = ''; message.setAttribute('role', 'alert'); footer.append(message); d.append(footer);
    actions(footer).append(button('Salvar configuração', async () => { await write('produto_salvar', { produto_id: id, tipo: type.value, versao: product.versao, ativo: active.checked, quantidade_combo: Number(count.value), componentes: type.value === 'simples' ? [] : rowsValue(componentRows), acrescimos: rowsValue(extraRows) }); closeDialog(); await render(); }, { primary: true }));
  }
  function renderSettings() {
    const box = panel(body, 'Configurações Express'), tables = field(box, 'Quantidade de mesas', 'number', st.ctx.mesas); tables.min = '0'; tables.max = '500';
    box.append(el('p', 'Senhas de 1 a 999 · reinício a cada caixa · fechamento somente sem pendências.', 'ex-muted'));
    actions(box).append(button('Salvar', async () => { await write('config_salvar', { mesas: Number(tables.value) }); await refresh(); notify('Configuração salva.', true); }, { primary: true }), button('Impressoras', abrirImpressoras), button('Tributação rápida · Fiscal', abrirFiscal));
  }
  function keydown(event) {
    if (!st.running || root.classList.contains('hidden') || event.altKey || event.ctrlKey || event.metaKey || st.dialog?.open) return;
    if (event.key === 'F2') { event.preventDefault(); newOrder().catch(notify); }
    if (event.key === 'F4') { event.preventDefault(); const input=root.querySelector('input[type="search"]'); if(input){input.focus();input.select();} }
    if (event.key === 'F8' && st.detail?.estado === 'aberto' && can('caixa')) { event.preventDefault(); payment(st.detail).catch(notify); }
  }
  function stop() { st.running = false; st.epoch++; clearInterval(st.timer); st.timer = null; closeDialog(); document.removeEventListener('keydown', keydown); }
  async function start() {
    if (st.running) { await refresh(); return; }
    st.running = true; st.epoch++; st.user = acessoAtual().userId; st.ctx = await rpc('contexto');
    if (st.company !== st.ctx.empresa_id) { st.selected = null; st.detail = null; } st.company = st.ctx.empresa_id;
    try { st.pending = JSON.parse(localStorage.getItem(pendingKey()) || 'null'); } catch { st.pending = null; }
    shell(); await render(); document.addEventListener('keydown', keydown);
    // Sem polling: leituras somente ao abrir, pesquisar, concluir uma ação ou clicar em Atualizar.
  }
  let initializing = null;
  return {
    start() {
      if (initializing) return initializing;
      initializing = start().catch(error => { stop(); throw error; }).finally(() => { initializing = null; });
      return initializing;
    },
    stop
  };
}
