'use strict';
const fs = require('node:fs');
const path = require('node:path');

function sistemaDir(fromDir) {
  return fromDir ? path.resolve(fromDir) : path.join(__dirname);
}

function lerBloco(root, nome) {
  return fs.readFileSync(path.join(root, 'blocos', nome), 'utf8');
}

function inserirBloco(js, marcador, conteudo) {
  if (!js.includes(marcador)) return js;
  return js.replace(marcador, () => conteudo.replace(/\s+$/, ''));
}

function montarFonteErp(dir) {
  const root = sistemaDir(dir);
  let html = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
  html = html.replace(/<link rel="stylesheet" href="\.\/erp\.css[^"]*">/, () => {
    const css = fs.readFileSync(path.join(root, 'erp.css'), 'utf8');
    return '<style>' + css + '</style>';
  });
  html = html.replace(/<script type="module" src="\.\/erp-app\.js[^"]*"><\/script>/, () => {
    let js = fs.readFileSync(path.join(root, 'erp-app.js'), 'utf8');
    const clientesPath = path.join(root, 'blocos', 'clientes.js');
    if (fs.existsSync(clientesPath) && js.includes('/* [[bloco:clientes-lista]] */')) {
      const clientes = lerBloco(root, 'clientes.js');
      const corte = clientes.indexOf('async function carregarClientes(){');
      if (corte < 0) throw new Error('Bloco de clientes incompleto');
      js = inserirBloco(js, '/* [[bloco:clientes-lista]] */', clientes.slice(0, corte));
      js = inserirBloco(js, '/* [[bloco:clientes-resto]] */', clientes.slice(corte));
    }
    const fornecedoresPath = path.join(root, 'blocos', 'fornecedores.js');
    if (fs.existsSync(fornecedoresPath) && js.includes('/* [[bloco:fornecedores]] */')) {
      js = inserirBloco(js, '/* [[bloco:fornecedores]] */', lerBloco(root, 'fornecedores.js'));
    }
    const produtosPath = path.join(root, 'blocos', 'produtos.js');
    if (fs.existsSync(produtosPath) && js.includes('/* [[bloco:produtos]] */')) {
      const produtos = lerBloco(root, 'produtos.js');
      const corteInativar = produtos.indexOf('// ---------- Inativar / Reativar produto (Migration 046) ----------');
      if (corteInativar < 0) throw new Error('Bloco de produtos incompleto');
      js = inserirBloco(js, '/* [[bloco:produtos]] */', produtos.slice(0, corteInativar));
      js = inserirBloco(js, '/* [[bloco:produtos-inativar]] */', produtos.slice(corteInativar));
    }
    const estoquePath = path.join(root, 'blocos', 'estoque.js');
    if (fs.existsSync(estoquePath) && js.includes('/* [[bloco:estoque]] */')) {
      const estoque = lerBloco(root, 'estoque.js');
      const corteModal = estoque.indexOf("$('filtro-estoque-situacao').addEventListener('change', () => carregarEstoque(1));");
      if (corteModal < 0) throw new Error('Bloco de estoque incompleto');
      js = inserirBloco(js, '/* [[bloco:estoque]] */', estoque.slice(0, corteModal));
      js = inserirBloco(js, '/* [[bloco:estoque-modal]] */', estoque.slice(corteModal));
    }
    const usuariosPath = path.join(root, 'blocos', 'usuarios.js');
    if (fs.existsSync(usuariosPath) && js.includes('/* [[bloco:usuarios-inicio]] */')) {
      const usuarios = lerBloco(root, 'usuarios.js');
      const corteLista = usuarios.indexOf('async function carregarUsuarios(){');
      const corteAcoes = usuarios.indexOf("$('btn-novo-usuario').addEventListener('click', () => abrirModalUsuario(null));");
      const corteAtualizacao = usuarios.indexOf('// Lista proprietários, funcionários e garçons; a autorização real é aplicada no banco.');
      if (corteLista < 0 || corteAcoes < 0 || corteAtualizacao < 0) throw new Error('Bloco de usuários incompleto');
      js = inserirBloco(js, '/* [[bloco:usuarios-inicio]] */', usuarios.slice(0, corteLista));
      js = inserirBloco(js, '/* [[bloco:usuarios-lista]] */', usuarios.slice(corteLista, corteAcoes));
      js = inserirBloco(js, '/* [[bloco:usuarios-acoes]] */', usuarios.slice(corteAcoes, corteAtualizacao));
      js = inserirBloco(js, '/* [[bloco:usuarios-atualizacao]] */', usuarios.slice(corteAtualizacao));
    }
    const configuracoesPath = path.join(root, 'blocos', 'configuracoes.js');
    if (fs.existsSync(configuracoesPath) && js.includes('/* [[bloco:configuracoes]] */')) {
      js = inserirBloco(js, '/* [[bloco:configuracoes]] */', lerBloco(root, 'configuracoes.js'));
    }
    const relatoriosPath = path.join(root, 'blocos', 'relatorios.js');
    if (fs.existsSync(relatoriosPath) && js.includes('/* [[bloco:relatorios]] */')) {
      js = inserirBloco(js, '/* [[bloco:relatorios]] */', lerBloco(root, 'relatorios.js'));
    }
    const financeiroPath = path.join(root, 'blocos', 'financeiro.js');
    if (fs.existsSync(financeiroPath) && js.includes('/* [[bloco:financeiro]] */')) {
      js = inserirBloco(js, '/* [[bloco:financeiro]] */', lerBloco(root, 'financeiro.js'));
    }
    const mariaPath = path.join(root, 'blocos', 'maria.js');
    if (fs.existsSync(mariaPath) && js.includes('/* [[bloco:maria]] */')) {
      js = inserirBloco(js, '/* [[bloco:maria]] */', lerBloco(root, 'maria.js'));
    }
    const notasPath = path.join(root, 'blocos', 'notas-entrada.js');
    if (fs.existsSync(notasPath) && js.includes('/* [[bloco:notas-entrada]] */')) {
      js = inserirBloco(js, '/* [[bloco:notas-entrada]] */', lerBloco(root, 'notas-entrada.js'));
    }
    const fiscalPath = path.join(root, 'blocos', 'fiscal.js');
    if (fs.existsSync(fiscalPath) && js.includes('/* [[bloco:fiscal]] */')) {
      js = inserirBloco(js, '/* [[bloco:fiscal]] */', lerBloco(root, 'fiscal.js'));
    }
    const caixaComandasPath = path.join(root, 'blocos', 'caixa-comandas.js');
    if (fs.existsSync(caixaComandasPath) && js.includes('/* [[bloco:caixa-comandas]] */')) {
      js = inserirBloco(js, '/* [[bloco:caixa-comandas]] */', lerBloco(root, 'caixa-comandas.js'));
    }
    const petPath = path.join(root, 'blocos', 'pet.js');
    if (fs.existsSync(petPath) && js.includes('/* [[bloco:pet]] */')) {
      js = inserirBloco(js, '/* [[bloco:pet]] */', lerBloco(root, 'pet.js'));
    }
    const pdvPath = path.join(root, 'blocos', 'pdv.js');
    if (fs.existsSync(pdvPath) && js.includes('/* [[bloco:pdv]] */')) {
      js = inserirBloco(js, '/* [[bloco:pdv]] */', lerBloco(root, 'pdv.js'));
    }
    const gastronomiaPath = path.join(root, 'blocos', 'gastronomia.js');
    if (fs.existsSync(gastronomiaPath) && js.includes('/* [[bloco:gastronomia]] */')) {
      js = inserirBloco(js, '/* [[bloco:gastronomia]] */', lerBloco(root, 'gastronomia.js'));
    }
    const barPath = path.join(root, 'blocos', 'bar.js');
    if (fs.existsSync(barPath) && js.includes('/* [[bloco:bar]] */')) {
      js = inserirBloco(js, '/* [[bloco:bar]] */', lerBloco(root, 'bar.js'));
    }
    js = js.replace(/\/\/ \[\[carregar-bloco:[^\]]+\]\][\s\S]*?document\.body\.appendChild\(s\);\r?\n\}\);\r?\n?/g, '');
    const nl = html.includes('\r\n') ? '\r\n' : '\n';
    const corpo = js.endsWith('\n') || js.endsWith('\r\n') ? js : js + nl;
    return '<script type="module">' + nl + corpo + '</script>';
  });
  html = html.replace(/\s*<script src="\.\/blocos\/[^"]+\.js[^"]*"(?: defer)?><\/script>/g, '');
  return html;
}

function lerFonteErp() {
  return montarFonteErp(__dirname);
}

module.exports = { montarFonteErp, lerFonteErp };
