export const EXPRESS_FORMAS = ['Dinheiro', 'Pix', 'Cartão de Crédito', 'Cartão de Débito'];
export const dinheiroExpress = value => Number(value || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
export const escaparExpress = value => String(value ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
export function validarEscolhasExpress(produto, escolhas, extras) {
  let count = 0;
  for (const component of produto.componentes || []) {
    const n = Number(escolhas[component.produto_id] ?? (produto.tipo === 'prato' ? component.padrao : 0) ?? 0);
    if (!Number.isInteger(n) || n < Number(component.minimo || 0) || n > Number(component.maximo)) throw Error('Confira as quantidades dos componentes.');
    count += n;
  }
  if (produto.tipo === 'combo' && count !== Number(produto.quantidade_combo)) throw Error(`Complete ${produto.quantidade_combo} itens do combo.`);
  let adicional = 0;
  for (const extra of produto.acrescimos || []) {
    const n = Number(extras[extra.produto_id] || 0);
    if (!Number.isInteger(n) || n < 0 || n > Number(extra.maximo)) throw Error('Confira a quantidade de acréscimos.');
    adicional += n * Number(extra.preco);
  }
  return { selecionados: count, totalUnitario: Math.round((Number(produto.preco_venda) + adicional) * 100) / 100 };
}
export function comprovanteExpressHtml(data) {
  const esc = escaparExpress, money = dinheiroExpress;
  const rows = (data.itens || []).filter(i => !i.descritivo || !i.nome.startsWith('SENHA:')).map(i => i.descritivo
    ? `<div class="detalhe">${esc(i.nome)}</div>`
    : `<div class="item"><span>${esc(i.quantidade)} × ${esc(i.nome)}</span><b>${esc(money(i.subtotal))}</b></div>`).join('');
  const senhaNoCabecalho = data.senha_cabecalho === true;
  const senha = data.senha == null ? '' : `<div class="senha">SENHA<strong>${esc(data.senha)}</strong></div>`;
  const html = `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'"><title>Express — comprovante</title><style>@page{size:80mm auto;margin:3mm}*{box-sizing:border-box}body{width:74mm;margin:0 auto;color:#000;background:#fff;font:12px monospace;overflow-wrap:anywhere}h1{font-size:16px;text-align:center}.senha{text-align:center;border-block:2px solid #000;margin:10px 0;padding:8px}.senha strong{display:block;font-size:48px}${senhaNoCabecalho ? ".senha strong{font-size:62.4px;font-weight:700}" : ""}header{text-align:center}.item{display:flex;justify-content:space-between;gap:8px;margin-top:9px}.item b{white-space:nowrap}.detalhe{white-space:pre-wrap;margin:3px 0}.total{font-size:18px;font-weight:bold;border-top:1px dashed;margin-top:12px;padding-top:8px}footer{text-align:center;margin:12px 0} @media screen{body{padding:8px}}</style></head><body><header><h1>${esc(data.empresa)}</h1>${senhaNoCabecalho ? senha : ''}COMPROVANTE NÃO FISCAL${data.cancelada ? '<p>VENDA CANCELADA</p>' : ''}</header>${senhaNoCabecalho ? '' : senha}<p>Express · ${esc(data.origem)}${data.mesa ? ' · Mesa ' + esc(data.mesa) : ''}<br>Atendimento ${esc(data.ordem)} · Venda ${esc(data.venda)}<br>${esc(data.data_hora)}</p>${rows}<p class="total">TOTAL: ${esc(money(data.total))}</p>${(data.pagamentos || []).map(p => `<p>${esc(p.forma)}: ${esc(money(p.valor))}</p>`).join('')}<footer>${data.senha != null ? 'Aguarde a chamada da sua senha.' : 'Obrigado pela preferência.'}</footer></body></html>`;
  if (data.vias !== 2) return html;
  const start = html.indexOf('<body>') + 6, end = html.indexOf('</body>');
  const content = html.slice(start, end);
  return html.slice(0, start) + '<style>.ex-copy{break-after:page;page-break-after:always}.ex-copy:last-child{break-after:auto;page-break-after:auto}</style>' + ['VIA DO CLIENTE', 'VIA DO ESTABELECIMENTO'].map(label => '<section class="ex-copy"><p style="text-align:center">' + label + '</p>' + content + '</section>').join('') + html.slice(end);

}
