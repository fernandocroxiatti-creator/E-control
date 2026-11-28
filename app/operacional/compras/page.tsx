import { selectOperationalContext, unauthorizedOperationalContextMessage } from "@/lib/companies/operational-context-selection";
import Link from "next/link";
import { PurchaseOrders } from "@/app/components/operational-catalog";
import { getOperationalTransactionContexts, operationalContextMessage } from "@/lib/companies/authorized-transaction-context";
import { authorizeRouteTransaction, isRouteAuthorized, operationalRouteTransaction, routeTransactionTitle } from "@/lib/operational/transaction-focus";
import { listOperationalProductOptions, listOperationalPurchaseOrders, listOperationalPurchaseReceiving, listOperationalPurchaseReceipts, listOperationalSupplierOptions } from "@/lib/operational/read-model";
import { getSupabaseEnv } from "@/lib/supabase/env";
import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
type Search = { empresa?: string; filial?: string; q?: string; status?: string; page?: string; tx?: string };
const page = (value: string | undefined) => Number.isSafeInteger(Number(value)) && Number(value) > 0 ? Number(value) : 1;
const status = (value: string | undefined) => ["draft", "submitted", "partially_received", "received", "cancelled"].includes(value ?? "") ? value! : null;
function pageLink(search: Search, value: number) { const query = new URLSearchParams(); for (const [key, item] of Object.entries({ ...search, page: value })) if (item) query.set(key, String(item)); return `/operacional/compras?${query}`; }
function catalogLink(code: "BP01" | "MM01", tenantId: string, branchId: string) { return `/operacional/cadastros?${new URLSearchParams({ tx: code, empresa: tenantId, filial: branchId }).toString()}`; }

export default async function OperationalPurchasesPage({ searchParams }: { searchParams: Promise<Search> }) {
  const search = await searchParams; const client = await createClient();
  if (!client) return <p className="master-notice">Integração indisponível.</p>;
  const { data: { user } } = await client.auth.getUser(); const access = user ? await getOperationalTransactionContexts(client, user.id) : { status: "no_active_membership" as const, contexts: [] };
  const contexts = access.contexts; const selected = selectOperationalContext(access.contexts, search);
  if (!selected && (search.empresa !== undefined || search.filial !== undefined)) return <p role="alert" className="master-notice">{unauthorizedOperationalContextMessage}</p>;
  const tx = operationalRouteTransaction(search.tx); const requestedTx = tx === "ME21N" || tx === "ME23N" || tx === "ZGR01" ? tx : null;
  const [createAccess, readAccess, receiptAccess] = selected ? await Promise.all([
    authorizeRouteTransaction(client, "ME21N", selected.tenantId, selected.branchId),
    authorizeRouteTransaction(client, "ME23N", selected.tenantId, selected.branchId),
    authorizeRouteTransaction(client, "ZGR01", selected.tenantId, selected.branchId),
  ]) : [null, null, null];
  const allowCreate = isRouteAuthorized(createAccess) && createAccess?.status === "authorized";
  const allowRead = isRouteAuthorized(readAccess) && readAccess?.status === "authorized";
  const allowReceipt = isRouteAuthorized(receiptAccess) && receiptAccess?.status === "authorized";
  const requestedAllowed = requestedTx === "ME21N" ? allowCreate : requestedTx === "ME23N" ? allowRead : requestedTx === "ZGR01" ? allowReceipt : allowCreate || allowRead || allowReceipt;
  const enabled = Boolean(getSupabaseEnv()?.operationalEnabled); const currentPage = page(search.page); const selectedStatus = status(search.status);
  const [orders, suppliers, products, receiving, receipts] = selected && enabled && requestedAllowed ? await Promise.all([
    allowRead ? listOperationalPurchaseOrders(selected.tenantId, selected.branchId, { search: search.q?.trim() || null, status: selectedStatus, page: currentPage }) : Promise.resolve(undefined),
    allowCreate ? listOperationalSupplierOptions(selected.tenantId) : Promise.resolve(undefined),
    allowCreate ? listOperationalProductOptions(selected.tenantId) : Promise.resolve(undefined),
    allowReceipt ? listOperationalPurchaseReceiving(selected.tenantId, selected.branchId) : Promise.resolve(undefined),
    allowReceipt ? listOperationalPurchaseReceipts(selected.tenantId, selected.branchId) : Promise.resolve(undefined),
  ]) : [];
  const sourceUnavailable = Boolean(enabled && allowCreate && (suppliers?.status === "unavailable" || products?.status === "unavailable"));
  const orderReadUnavailable = Boolean(enabled && allowRead && orders?.status === "unavailable");
  const title = routeTransactionTitle(requestedTx) ?? "Pedidos de compra";
  const subtitle = requestedTx === "ME21N" ? "Crie rascunhos reais por filial; nenhum estoque, pagamento ou financeiro é gerado automaticamente." : requestedTx === "ME23N" ? "Consulte pedidos reais da empresa e filial selecionadas." : requestedTx === "ZGR01" ? "Receba pedidos enviados, inclusive parcialmente, com custo médio e auditoria por filial." : "Rascunhos empresariais por filial, sem efeitos automáticos no estoque ou financeiro.";
  return <>
    <div className="page-heading-row"><div><p className="page-kicker">E-CONTROL / COMPRAS{requestedTx ? ` / ${requestedTx}` : ""}</p><h1>{title}</h1><p className="page-subtitle">{subtitle}</p></div><div className="master-inline-actions"><span className="workspace-badge">{enabled ? "Operacional habilitado" : "Aguardando ativação"}</span>{requestedTx && <Link className="master-action" href="/operacional/compras">Voltar a compras</Link>}</div></div>
    {!requestedAllowed && selected ? <p className="master-notice">Acesso negado para {requestedTx ?? "Compras"}. O acesso direto pela URL não substitui a autorização da transação no banco.</p> : <><form className="master-filter-form" method="get"><input type="hidden" name="tx" value={requestedTx ?? ""} /><label>Contexto<select name="filial" defaultValue={selected?.branchId ?? ""}>{contexts.map((context) => <option key={`${context.tenantId}-${context.branchId}`} value={context.branchId}>{context.companyName} · {context.branchCode} — {context.branchName}</option>)}</select></label>{allowRead && <><label>Pesquisar<input name="q" type="search" maxLength={120} defaultValue={search.q ?? ""} placeholder="Fornecedor ou número" /></label><label>Situação<select name="status" defaultValue={selectedStatus ?? ""}><option value="">Todas</option><option value="draft">Rascunho</option><option value="submitted">Enviado</option><option value="cancelled">Cancelado</option></select></label></>}<button type="submit">Consultar</button></form>
      {selected ? <><PurchaseOrders tenantId={selected.tenantId} branchId={selected.branchId} enabled={enabled} allowCreate={allowCreate} allowRead={allowRead} allowReceipt={allowReceipt} suppliers={suppliers?.status === "ready" ? suppliers.data : []} products={products?.status === "ready" ? products.data : []} orders={orders?.status === "ready" ? orders.data.rows : []} receiving={receiving?.status === "ready" ? receiving.data : []} receipts={receipts?.status === "ready" ? receipts.data : []} />{enabled && allowCreate && suppliers?.status === "ready" && products?.status === "ready" && (!suppliers.data.length || !products.data.length) && <p className="master-notice">{!suppliers.data.length && <>Não há fornecedores ativos. <Link href={catalogLink("BP01", selected.tenantId, selected.branchId)}>Cadastrar fornecedor (BP01)</Link>. </>}{!products.data.length && <>Não há produtos ativos. <Link href={catalogLink("MM01", selected.tenantId, selected.branchId)}>Cadastrar produto (MM01)</Link>. </>}Depois, retorne à ME21N para criar um rascunho real.</p>}{(sourceUnavailable || orderReadUnavailable || (allowReceipt && (receiving?.status === "unavailable" || receipts?.status === "unavailable"))) && <p className="master-notice">A transação foi validada, mas a API correspondente ainda não está disponível neste ambiente. Nenhuma criação é simulada; a migration da Fase 1 precisa ser instalada antes de usar recebimentos.</p>}{allowRead && orders?.status === "ready" && <nav className="master-pagination" aria-label="Paginação de pedidos de compra"><span>Página {orders.data.page}</span>{orders.data.page > 1 ? <Link href={pageLink(search, orders.data.page - 1)}>Anterior</Link> : <span aria-disabled="true">Anterior</span>}{orders.data.hasMore ? <Link href={pageLink(search, orders.data.page + 1)}>Próxima</Link> : <span aria-disabled="true">Próxima</span>}</nav>}</> : <p className="master-notice">{operationalContextMessage(access.status)}</p>}<p className="master-notice">A consulta e os rascunhos exigem ME21N e ME23N; recebimentos exigem ZGR01. Todas dependem de aprovação global, grant e disponibilidade empresarial — e não criam financeiro.</p></>}
  </>;
}
