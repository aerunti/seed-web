# SeedWeb — PRD do MVP

**Status:** rascunho para revisão  
**Piloto:** Codekeep Seed  
**Plataforma inicial:** Linux x86-64

## Produto e público

SeedWeb é um framework web modular para a linguagem Seed. A primeira versão atende pequenas equipes que desenvolvem e mantêm vários sistemas internos com auxílio de LLMs. A equipe deve conseguir começar com uma aplicação autenticada, acrescentar módulos de negócio e atualizar uma instalação com dados existentes. A evolução para ambientes enterprise parte desse mesmo fluxo e acrescenta integrações e capacidades operacionais conforme a necessidade dos clientes.

O piloto é o Codekeep Seed, um gerenciador de demandas de software que reúne solicitações de novos sistemas, pedidos de funcionalidades e defeitos. A descrição inicial prevê triagem kanban, histórico de alterações e uma API REST para agentes. O piloto usa a proposta e o scaffold existentes como ponto de partida.

## O que queremos demonstrar publicamente

- **Início rápido.** Um comando cria um projeto SeedWeb executável com estrutura conhecida, uma rota, configuração de identidade e exemplos de testes.
- **Expansão por módulos.** Uma demonstração acrescenta demandas a uma instalação com usuários e sistemas cadastrados. O público consegue ver o código, as dependências, as permissões e a migração.
- **Mudanças revisáveis com auxílio de LLM.** Um mantenedor localiza uma regra existente, pede uma alteração ao agente, revisa o diff e executa os testes. O projeto de exemplo inclui um mapa do código e os comandos usuais.
- **Operação previsível em Linux.** O guia leva do build à publicação e documenta dependências, limites de requisição e concorrência, diagnóstico, atualização e restauração.

## Requisitos do MVP

| Área | Entrega |
|---|---|
| Projeto e ferramentas | Modelo inicial, configuração validada, comandos usuais do Seed para verificar, executar, testar e compilar, e tutorial do primeiro módulo. |
| Composição | Cada módulo registra explicitamente dependências, rotas, permissões, migrações e navegação. O build detecta dependências ausentes e rotas conflitantes. A aplicação compila em um executável e roda como um serviço. |
| HTTP e interface | Rotas por método e caminho, parâmetros nomeados de um segmento com valores capturados no contexto da requisição, funções nomeadas, validação de parâmetros de caminho e rejeição de query parameters repetidos, HTML renderizado no servidor com escape por padrão, proteção CSRF em formulários autenticados, respostas JSON e contrato OpenAPI para a API do piloto. |
| Identidade e RBAC | Sessões revogáveis, autorização no servidor por identidade, ação e recurso, e um contrato para conectar provedores opcionais de identidade. O RBAC se aplica à interface e à API. Agentes recebem credenciais próprias, revogáveis e com permissões limitadas. |
| Dados | PostgreSQL no piloto. Consultas parametrizadas, transações e migrações versionadas com ordem explícita. Cada módulo controla as escritas sobre seus próprios dados e oferece funções públicas aos outros módulos. |
| Testes e operação | Testes de rotas e permissões, integração com HTTP e PostgreSQL reais, logs com identificador da requisição, verificação de saúde, encerramento controlado e guia de implantação atrás de proxy TLS, backup e restauração. |
| Limites | Valores padrão e comportamento documentado para tamanho de cabeçalhos e corpo, prazos de leitura e escrita e concorrência. Recursos temporários seguem o escopo da requisição, inclusive quando ocorre uma falha. |

## Identidade, autenticação e integrações opcionais

O módulo de identidade do SeedWeb fornece autenticação local, sessões, identificação interna e RBAC sem depender de um provedor externo específico. Autenticação local é a opção básica do framework. Cada instalação pode habilitar adaptadores externos conforme sua necessidade. LDAP e Active Directory, provedores de SSO via OpenID Connect ou SAML e integrações OAuth 2.0 são opcionais. OpenID Connect é uma opção de autenticação. OAuth 2.0 serve à autorização delegada para APIs. O framework deve oferecer suporte a i18n. A documentação do código e os identificadores técnicos usam inglês. O Codekeep será localizado para português.

Cada adaptador de login entrega uma identidade externa verificada ao módulo de identidade. O starter SeedWeb oferece login OIDC opcional com mapeamento administrativo prévio para uma conta local ativa: `tenant_object` associa Entra por `tid`/`oid`, e `issuer_subject` associa OIDC genérico por `iss`/`sub`. O utilitário gerado registra esse vínculo explicitamente; o login não associa contas por e-mail nem concede permissões. Os módulos de negócio usam o identificador interno e as permissões da aplicação. Adaptadores e componentes de protocolo reutilizáveis seguem a regra de disponibilização primeiro em `seed-libs`. O MVP valida o adaptador exigido pelo Codekeep. Novos adaptadores são priorizados conforme a demanda.

## Login corporativo no Codekeep

No piloto do Codekeep, o cliente precisa aproveitar as contas Microsoft que já possui. A hipótese de implantação é Microsoft Entra ID via OpenID Connect, com registro restrito ao diretório do cliente e acesso atribuído pela TI. Confirmar com a TI se o ambiente usa Entra ID, AD local ou ambos. Se houver apenas AD local, confirmar se já existe um provedor de federação antes de definir o adaptador.

Ao entrar pela primeira vez, uma pessoa autorizada recebe um perfil no Codekeep automaticamente. O vínculo usa os identificadores do diretório e da conta, `tid` e `oid` no Entra. O perfil tem um identificador interno estável para autoria e auditoria. O provedor autentica a pessoa, e o Codekeep decide quais ações ela pode executar em cada sistema.

A integração deve usar um componente OIDC mantido e compatível com Linux. A sessão da aplicação tem seu próprio ciclo de vida. O piloto deve estabelecer com a TI o prazo máximo para remover o acesso de sessões abertas após revogação no diretório e comprovar esse comportamento.

## Localização e idiomas

O SeedWeb deve permitir que aplicações traduzam mensagens e conteúdo apresentado às pessoas. O idioma do framework e da documentação do código é inglês. O Codekeep do piloto apresenta sua interface em português. Proposta implementada no piloto: escolher o idioma pela preferência salva na conta quando ela corresponder a um locale disponibilizado pela aplicação; senão, negociar Accept-Language; se nenhum locale corresponder, usar o fallback configurado pela aplicação. A preferência é global por usuário e independente do dispositivo. O SeedWeb oferece a regra de seleção, e o Codekeep persiste a preferência e permite editá-la em uma tela autenticada. A confirmação formal dessa precedência continua pendente. Catálogos e formatos locais continuam a ser definidos conforme os requisitos.

## Onde cada capacidade deve ficar

| Projeto | Responsabilidade |
|---|---|
| `seed-libs` | Bibliotecas reutilizáveis por projetos Seed. Aproveitar os pacotes já existentes e disponibilizar primeiro aqui qualquer capacidade genérica necessária ao piloto, com interface documentada e exemplo independente do framework. |
| `seed-web` | Composição das bibliotecas, contrato e registro de módulos, integração da identidade com sessões e permissões, modelo de projeto, ferramentas e deploy de referência. |
| `codekeep` | Configuração do cliente, catálogo de sistemas, demandas, triagem, regras de acesso por sistema, histórico de alterações e API de trabalho para agentes. |

O framework fica fora do núcleo da linguagem. O caminho padrão usa funções nomeadas, contratos explícitos e erros recuperáveis via `Result`. Se o build gerar código, a saída deve ser Seed legível. Cada dependência deve ter uma razão verificável no piloto.

## Etapas e aceite do piloto

1. **Fundação.** Uma pequena equipe cria e executa a aplicação em Linux. Uma funcionária autorizada entra com a conta corporativa e recebe um perfil sem cadastro manual. Uma conta sem atribuição tem o acesso recusado. O teste de revogação confirma o prazo acordado com a TI.
2. **Expansão modular.** A equipe acrescenta o módulo de demandas. Ao registrar uma solicitação para criar um sistema, o fluxo também cria a entrada correspondente no catálogo de sistemas. Em uma instalação com dados, aplica as migrações e confirma que usuários, sistemas e permissões existentes foram preservados.
3. **Uso e evolução.** A equipe tria uma demanda no kanban, consulta seu histórico e usa a API. Uma pessoa autorizada altera uma demanda do sistema A. Uma credencial de agente restrita ao sistema B tem a mesma ação recusada. O histórico identifica o autor da alteração bem-sucedida.
4. **Primeira mudança assistida.** Um mantenedor usa um LLM para acrescentar uma regra, como exigir justificativa ao reabrir uma demanda. Ele localiza o módulo, revisa a mudança, roda os testes e atualiza o serviço. O piloto também demonstra restauração a partir de backup.
5. **Comportamento sob carga.** Uma execução reproduzível registra p95 de latência, memória e taxa de erros. O teste aciona limites com conexões lentas ou excesso de concorrência e observa a recuperação do serviço.

Medir tempo até o primeiro projeto rodando, tempo até a primeira alteração com teste, tempo para acrescentar um módulo e passos manuais para publicar uma atualização. Registrar a configuração da medição e as dificuldades do mantenedor antes de definir metas públicas.

## Evolução para enterprise

O MVP usa uma organização por instalação. A autorização leva em conta o recurso, a identidade persistida independe da forma de login e as dependências entre módulos são explícitas. O piloto também estabelece um processo de atualização com dados existentes e uma política inicial para mudanças incompatíveis da API.

A ordem das próximas entregas depende dos clientes. Entre as opções estão papéis geridos pelo diretório, provisionamento automatizado, exportação de auditoria, operação com réplicas e uma política formal de suporte e compatibilidade. Hospedar várias organizações na mesma instalação exige um projeto próprio de isolamento. O primeiro cliente valida o login corporativo como integração opcional do SeedWeb, habilitada no Codekeep.

## Decisões confirmadas pelo responsável do produto

- O módulo de identidade inclui autenticação local básica. Provedores corporativos continuam opcionais.
- O primeiro módulo de negócio do piloto é gestão de demandas. Uma demanda de criação de sistema também cria o registro desse sistema no catálogo.
- A documentação do código e identificadores técnicos usam inglês.
- O SeedWeb oferece suporte a i18n e o Codekeep será localizado para português.
- A implementação do piloto usa preferência de conta suportada, Accept-Language e fallback da aplicação, nessa ordem; o Codekeep persiste a preferência e oferece uma tela autenticada para alterá-la. A aprovação formal da política ainda está pendente.
- O SeedWeb adota a licença MIT.
- PostgreSQL continua o alvo principal de produção; a evolução multi-banco acrescenta MySQL/MariaDB e SQLite sob um contrato comum de persistência. Os testes de integração usam PostgreSQL e MySQL/MariaDB em contêineres Podman e SQLite embarcado.
- A aplicação deve funcionar corretamente atrás de proxy reverso com usher, nginx, Apache httpd e Caddy, validada por uma suíte automatizada de compatibilidade para os quatro.

## Estratégia de evolução

O plano para fechar lacunas em relação a frameworks consolidados é organizado em fases registradas em `docs/ROADMAP.md`:

1. **Base confiável:** licença MIT, política de compatibilidade, matriz de testes multi-banco em Podman, validação de carga/shutdown e deploy/restore.
2. **Núcleo de desenvolvimento:** dispatch verificado, validação de entrada, templates com loops/condicionais/includes e test client.
3. **Dados e produtividade:** contrato de persistência neutro com PostgreSQL, MySQL/MariaDB e SQLite, pool de conexões, repositórios leves e scaffold de módulo CRUD.
4. **Runtime e proxies:** suíte automatizada usher/nginx/Apache/Caddy, limites e streaming HTTP, integração de deploy com os proxies.
5. **Identidade e produto:** decisões abertas de conta/auditoria, OIDC validado ponta a ponta nos três bancos e ciclo de sessão completo.
6. **Maturidade:** distribuição versionada de pacotes, benchmarks públicos, auditoria externa e releases estáveis.

Fora do escopo: ORM estilo ActiveRecord, admin universal, ecossistema de plugins/SPA e adaptadores LDAP/SAML/OAuth genérico sem demanda de cliente. Detalhes técnicos e critérios de aceite ficam em `docs/SPECS.md` e `docs/ROADMAP.md`.

## Questões em aberto

- [ ] Confirmar como política de produto a precedência já implementada (preferência de conta suportada, Accept-Language, fallback da aplicação) e o fallback pt-BR do Codekeep.
- [ ] Quando o Codekeep usa Entra ID, a autenticação local fica habilitada para contingência administrativa ou é desativada?
- [ ] Aprovar ou revisar ADR-0012: papel global separado dos papéis por sistema, atribuição inicial no bootstrap, proteção do último administrador e trilha de auditoria para ativar/desativar contas.
- [ ] Aprovar ou revisar ADR-0013: owner do sistema de origem aprova/rejeita a demanda de novo sistema; decidir autoconfirmação, owner único e se a autoridade deve ser global ou configurável.

## Referências

- Codekeep Seed — `../codekeep/README.md` no Evolua.
- [Microsoft Learn — OpenID Connect](https://learn.microsoft.com/entra/identity-platform/v2-protocols-oidc)
- [OpenID Connect Core 1.0 — ID Token validation](https://openid.net/specs/openid-connect-core-1_0-final.html#IDTokenValidation)
- [Microsoft Learn — Referência de claims do token de identidade](https://learn.microsoft.com/en-us/entra/identity-platform/id-token-claims-reference)
