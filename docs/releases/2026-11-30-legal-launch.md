# Pacote jurídico do lançamento oficial

Base: Production `466fa7bace7bd9e8d74a9ac91322d57347124573`. Integração isolada; preserva branches anteriores. Sem publicação autorizada nesta preparação.

Textos aprovados pelo proprietário: versão `2026-11-30-v1`.

- Termos: `a4723adac28668348933a5e0d3305831a88018b7dff68f565e0817dbe054f930`.
- Política: `f0e43a18cf849d79a7b01b0f56b909351472c6a469dc0555a279044995bd765e`.

Hashes do conteúdo canônico UTF-8: título e corpo de cada seção separados por uma quebra de linha, seções separadas por duas, sem quebra final. Perfil oficial é configuração server-only `ECONTROLL_LEGAL_OPERATOR_JSON`; dados pessoais não estão versionados. Snapshot recusa configuração cujo conteúdo não corresponde aos hashes aprovados. Mudanças de texto/perfil exigem nova revisão e versão. Não se declara conformidade jurídica integral.

Única migration deste pacote, já existente e preservada:
`20261128160000_legal_terms_acceptance.sql`
SHA-256 `527da91b1e2c539f06900b5588be7133a38c81e062400e3cb3d8a373ce4e336e`.

Publicação requer autorização específica para push, aplicação da migration, inserção dos dois textos aprovados nos catálogos jurídicos com vigência, configuração server-only, promoção de main, deploy e homologação autenticada. SQL privado de ativação não cria grants nem aceites: SHA-256 `33269d793d35e8d11ab443170d6c6921f6dc174d81e48bcdce7ca7460447700a`. Arquivo privado excluído do Git. Aceite é ação legítima do usuário, não registro administrativo retroativo.

Não promover a branch histórica com mudanças paralelas. Este pacote deriva diretamente da revisão publicada. Não inclui novos módulos ou novos fluxos de autocadastro; contratação e onboarding existentes preservam ativação e disponibilização manual pelo Admin Master. Zero grants globais; ZIV01 bloqueada.

Pendências legais não são resolvidas pela decisão comercial: mecanismos de transferência por fluxo e termos aplicáveis das contas; localização OneDrive pessoal; conservação por categoria e exclusão; documentação/execução dos deveres de atendimento, encarregado quando aplicável e incidentes. Contratação de advogado externo não é condição técnica imposta pelo software.

## Continuidade local

Falha histórica 30/11 foi registrada apenas como CalledProcessError. O executor anterior descartou stdout/stderr e temporários; causa específica não é recuperável com a evidência preservada. Não atribuir causa sem comprovação. Nova tentativa direta via Keychain passou em dump criptografado, checksum e restauração essencial.

Correção: códigos de falha por allowlist, exit code e histórico privado por execução; alerta persistente de falha e diálogo local do lançador, sem saída bruta/segredos. O diálogo fecha em até 30 segundos para não impedir o próximo calendário. Não é alerta remoto nem monitoramento independente da sessão do Mac. Mantém TLS, Keychain, criptografia, cópias existentes e revisão de retenção sem exclusão automática. Cópia em cache OneDrive continua distinta de comprovação remota.

## Verificações concluídas em 30/11/2026

- 212 testes Node; 15 testes de continuidade; lint, TypeScript e build aprovados. Build inicial com node_modules externo por symlink falhou por isolamento do Turbopack; dependências foram copiadas localmente e o build passou, sem mudança funcional para contornar a verificação.
- PostgreSQL jurídico testado em container descartável sem rede: rejeição de minuta, hash errado, versão futura/inativa, falsificação direta; idempotência, imutabilidade e isolamento entre usuários aprovados. Não repetida homologação operacional geral.
- Páginas locais HTTP 200; texto efetivamente renderizado das duas páginas corresponde aos hashes aprovados, sem aviso de minuta. Homologação autenticada em Production depende de publicação autorizada.
- Conjunto revisado: sem dados privados do responsável, credenciais ou arquivos de ambiente; diff sem erros.
- Alerta nativo de falha exibido e verificado. Execução final pelo launchd terminou com código 0, com calendário 03h00 preservado. Tentativa intermediária concorrente foi recusada pelo lock; repetição sem concorrência passou.
- Arquivo final do agendador: `econtroll-wlqsjwofypqxwleacsvh-20261130T115138Z-34160.minimum.pgdump.enc`.
- SHA-256: `d57b40f78493df9818d1d8e2c027e73728406b1b25f4ca2d9fc36229d1161739`.
- Três arquivos encontrados no OneDrive web e baixados; checksum externo aprovado, descriptografia e restauração essencial das tabelas/RPCs em container sem rede aprovadas. Preservados backups antigos, runtime anterior e diagnóstico histórico.
- Isto comprova a execução testada; não garante todas as futuras execuções nem restauração integral de Storage/configurações/ACL gerenciada. O alerta depende da sessão local e não é canal remoto.

Nenhum push, aplicação remota da migration, ativação do catálogo jurídico ou deploy realizado nesta preparação.
