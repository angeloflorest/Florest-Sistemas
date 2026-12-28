# Instruções para o builder

Objetivo: subir este código no repositório correto, publicar a **simulação** e, quando houver certificado, a **homologação**. Devolver os endereços do Swagger.

Se a versão 0.1 já foi publicada, siga igual: as migrações atualizam o banco sem perder dados.

## 1. Repositório

- Use um repositório próprio e privado. Este projeto é independente: não o coloque dentro de outro produto nem reaproveite banco, segredos ou infraestrutura de outro sistema.
- Se já existir um repositório destinado ao conector fiscal e ele tiver conteúdo, não sobrescreva. Abra uma branch e um merge request.
- Se não estiver claro qual é o repositório, pergunte ao responsável antes de subir.

```bash
sha256sum -c SHA256SUMS && rm SHA256SUMS   # só serve para conferir a entrega
git init -b main && git add . && git commit -m "Conector fiscal 0.2: conexão com os órgãos"
git remote add origin <URL_DO_REPOSITORIO> && git push -u origin main
```

## 2. Conferir

O arquivo `.gitlab-ci.yml` roda estilo, testes e montagem da imagem. Para conferir na máquina, siga "Testar" no `README.md`. **Só publique com todos os testes passando.**

O `Dockerfile` e o `docker-compose.yml` ainda não foram executados, porque o ambiente onde o projeto foi escrito não tinha Docker. Trate a primeira montagem como parte da conferência.

## 3. Publicar

1. Crie um PostgreSQL 16 ou superior, exclusivo. O usuário precisa poder criar papéis (`CREATEROLE`), porque a migração cria o `conector_app`, que faz o isolamento entre integradores.
2. Guarde `DATABASE_URL` no cofre de segredos.
3. Rode `python -m conector migrar` uma vez a cada versão, antes de subir a API.
4. Suba a imagem na porta 8000. Verificação de saúde: `GET /saude`.
5. Defina `URL_PUBLICA` com o endereço final e `AMBIENTE=simulacao`.
6. Coloque HTTPS e limite de requisições no balanceador ou gateway. A API ainda não limita por conta própria.
7. Crie uma chave por integrador com `python -m conector criar-integrador "NOME"` e entregue por canal seguro. Ela aparece uma única vez.

## 4. Validar o que foi publicado

```bash
CONECTOR_URL=https://endereco-publicado python exemplos/cliente_exemplo.py CHAVE
```

O roteiro emite os cinco documentos, simula queda do fisco, baixa XML e PDF, cancela e termina com `TUDO CERTO`. Ele cria uma empresa fictícia, então use uma chave só de teste.

## 5. Ligar a homologação

A homologação é um ambiente **separado**: outra instalação e outro banco. Ela fala com os órgãos de verdade, sem valor fiscal.

1. Libere a saída HTTPS (porta 443) para os domínios da SEFAZ de cada estado, `svrs.rs.gov.br`, `svc.fazenda.gov.br`, `sefazvirtual.fazenda.gov.br` e `nfse.gov.br`. O proxy de saída não pode abrir o TLS, senão o certificado da empresa não chega ao órgão.
2. Baixe as autoridades certificadoras da ICP-Brasil no repositório oficial do ITI (gov.br/iti), junte em um arquivo PEM e aponte em `CA_FISCO`. Muitos servidores dos órgãos usam essa cadeia. **Nunca desligue a conferência do certificado do servidor.**
3. Gere `CHAVE_COFRE` com `python -m conector gerar-chave` e guarde no cofre, com cópia segura. Sem ela, todos os certificados precisam ser enviados de novo.
4. Suba com `AMBIENTE=homologacao`.
5. A empresa precisa estar credenciada em homologação na SEFAZ do estado e, para serviço, habilitada no emissor nacional.
6. Cadastre a empresa, envie o certificado em `PUT /v1/empresas/{id}/certificado` e teste cada documento em `GET /v1/empresas/{id}/conexao?tipo=NFE`.
7. Se a empresa já emite por outro sistema, use outra série ou defina o próximo número em `PUT /v1/empresas/{id}/series`.
8. Emita um documento de cada tipo e registre o retorno. Rejeições nesta etapa são esperadas: guarde código, motivo e XML para correção.

O `exemplos/cliente_exemplo.py` só serve para a simulação.

## 6. Produção

Só depois da homologação aprovada pelo responsável e pelo contador. Use uma terceira instalação, com banco e `CHAVE_COFRE` próprios, e `AMBIENTE=producao`. Cada empresa ainda precisa ser liberada:

```bash
python -m conector liberar-producao CNPJ "Nome do integrador" "Nome de quem autorizou"
```

**Não execute esse comando sem ordem expressa do responsável.** A partir dele, as notas têm valor fiscal.

## 7. O que não fazer

- Não publicar com `PERMITIR_WEBHOOK_LOCAL=true`: isso abriria a rede interna.
- Não usar o mesmo banco em dois ambientes. O conector recusa, para não misturar a numeração.
- Não pedir certificado ou senha por mensagem, chamado ou repositório. O envio é feito pela própria empresa, na API.
- Não registrar o corpo das requisições em log de gateway ou proxy: ali passam certificado e dados de consumidores.
- Não editar uma migração já aplicada. Crie a próxima, `003_...sql`.

## 8. Devolver ao responsável

Entregue também aos integradores o `docs/GUIA-INTEGRACAO.md` e o `docs/CURLS.md`, com o endereço publicado e a chave de cada um.

Endereço do repositório, resultado da esteira, endereço do Swagger (`/docs`), saída do roteiro do passo 4 e qualquer ajuste feito no código.
