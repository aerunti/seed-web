# AGENTS.md

Leia este arquivo antes de trabalhar neste projeto.

## Estado e fontes de verdade

- `seed_web.md` é a skill LLM deste projeto (imports/links, APIs públicas do
  SeedWeb, padrão de CLI/HTTP e armadilhas do runtime Seed). Leia-a antes de
  implementar ou alterar código e siga suas orientações; em sessões de devtime
  ela é fornecida como `spec/seed_web.md`.
- docs/PRD.md contém objetivos, público, requisitos e questões abertas.
- docs/SPECS.md descreve os contratos técnicos aceitos.
- docs/ROADMAP.md registra sequência e estado do trabalho.
- Este repositório contém planejamento e uma implementação inicial. Não descreva funcionalidades propostas como implementadas.
- O Codekeep é o piloto de produto, não uma especificação completa do framework.

## Direção de produto e linguagem

- Linux x86-64 é o alvo inicial.
- O público inicial são pequenas equipes que mantêm vários sistemas.
- O primeiro módulo de negócio do Codekeep é gestão de demandas. Demandas para criar sistemas também inserem esses sistemas no catálogo.
- O SeedWeb oferece autenticação local e adaptadores externos opcionais.
- O SeedWeb deve suportar i18n. A interface do Codekeep será localizada para português.
- Documentação do código, comentários técnicos e identificadores usam inglês.
- Capacidades reutilizáveis devem ser implementadas e publicadas primeiro em seed-libs, com interface e exemplo independentes.
- O framework fica fora do núcleo de Seed. Prefira funções nomeadas, contratos explícitos e erros recuperáveis.

## Trabalho e documentação

- Marque propostas e hipóteses. Não invente decisões do cliente.
- Atualize PRD, especificação, roadmap, changelog e decisões quando uma mudança afetar seu conteúdo.
- Reutilize e inspecione pacotes existentes de seed-libs antes de propor outra implementação.
- Não crie tags nem publique releases sem revisão explícita.
