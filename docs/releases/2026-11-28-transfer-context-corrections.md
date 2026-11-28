# Correções de transferência e contexto operacional — 28/11/2026

Base publicada: `75e77604d5ace3640a91234e110da70fe7cfbc90`.

Estado: preparação local; publicação e aplicação remota dependem de autorização específica.

A homologação autenticada comprovou uma transferência de duas unidades entre as filiais piloto, preservando custo unitário de R$ 10 e valor total de R$ 20. Saldo insuficiente foi recusado. Os movimentos de entrada e saída e a auditoria apontam para a mesma transferência. A filial com grants exclusivos de estoque não recebeu acesso a vendas ou bancos.

Foram identificados três pontos a corrigir:

- ZTR01 apresentava erro de histórico mesmo sem executar a consulta.
- Não existia estorno vinculado da transferência. O pacote acrescenta estorno integral auditado pelo custo original, com idempotência e autorização nas duas filiais; bloqueia duplicidade, saldo insuficiente e consumo/reserva impeditivos.
- URLs com empresa ou filial não autorizada podiam selecionar silenciosamente outro contexto permitido. Agora os parâmetros explícitos devem corresponder ao mesmo contexto autorizado; o padrão só é escolhido quando omitidos.

A migration não concede grants empresariais, não altera disponibilizações ou registros históricos e não libera ZIV01. Os novos fatos de estorno só são criados mediante operação explícita autenticada.

O reteste do estorno em Production e do contexto explícito permanece pendente da publicação autorizada. A transferência piloto foi preservada para esse reteste. GO comercial não concedido.

## Migration única

`20261128150000_inventory_transfer_reversal.sql`

SHA-256: `7a16318f996599446164bda3f5a712f9c0c67c5d4d0161bd177074bc984617d3`

Aplicar após `20261128145000_cancelled_financial_obligation_read_balance.sql`, antes do código deste pacote. Compatível com a interface atual: preserva assinaturas das RPCs existentes e acrescenta RPCs de leitura e estorno; passa a exigir o grant de transferência também na filial de destino e saldo livre de reservas na origem.

## Validação local

- 208 testes Node aprovados.
- Lint, TypeScript e build aprovados.
- Regressão integral PostgreSQL 17.11 aprovada, incluindo testes com papel `authenticated`, médias de custo distintas, restauração dos valores originais, idempotência, duplicidade, tenant inválido, destino sem grant, reservas e consumo posterior.
- Revisão do diff e auditoria dos arquivos candidatos sem segredos ou evidências privadas.

Publicação proposta: backup/checksum/restauração isolada, push da branch, aplicação desta única migration, promoção de main, Vercel Production READY e retestes autenticados. Nenhuma cobrança, emissão fiscal ou concessão Master adicional faz parte deste pacote.
