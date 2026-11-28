"use client";
import { useActionState } from "react";
import { reverseInventoryTransferAction } from "@/app/actions/operational";
import { operationalIdle } from "@/lib/operational/action-state";
import { useOperationalRequest } from "@/lib/operational/use-operational-request";
import type { OperationalInventoryTransfer } from "@/lib/operational/read-model";
const money = (value: number | null) => value === null ? "Não avaliado" : Number(value).toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
export function InventoryTransfers({ tenantId, transfers, branches }: { tenantId: string; transfers: OperationalInventoryTransfer[]; branches: Array<{ branchId: string; branchCode: string }> }) {
  const branch = (id: string) => branches.find((entry) => entry.branchId === id)?.branchCode ?? "Filial sem acesso";
  return <section className="master-data-panel"><h2>Transferências registradas</h2><p>Estorno integral pelo custo original, sujeito à autorização nas duas filiais. Consumo ou reserva posterior no destino bloqueia o estorno.</p>{!transfers.length ? <p>Nenhuma transferência nesta filial.</p> : <div className="master-table-wrap" tabIndex={0}><table className="master-table"><thead><tr><th>Referência</th><th>Produto</th><th>Origem → destino</th><th>Quantidade</th><th>Custo unitário</th><th>Valor</th><th>Situação</th></tr></thead><tbody>{transfers.map((transfer) => <tr key={transfer.transfer_id}><td>{transfer.reference_note ?? transfer.transfer_id}</td><td>{transfer.item_code} · {transfer.item_name}</td><td>{branch(transfer.source_branch_id)} → {branch(transfer.destination_branch_id)}</td><td>{Number(transfer.quantity)}</td><td>{money(transfer.unit_cost)}</td><td>{money(transfer.total_value)}</td><td>{transfer.reversed_at ? "Estornada" : "Registrada"}{!transfer.reversed_at && transfer.unit_cost !== null && <Reversal tenantId={tenantId} transfer={transfer} />}</td></tr>)}</tbody></table></div>}</section>;
}
function Reversal({ tenantId, transfer }: { tenantId: string; transfer: OperationalInventoryTransfer }) {
  const [state, action, pending] = useActionState(reverseInventoryTransferAction, operationalIdle);
  const { request, prepareRequest } = useOperationalRequest(state);
  return <details><summary>Estornar transferência</summary><form action={action} onSubmit={() => prepareRequest()} className="master-v2-form"><input type="hidden" name="tenant_id" value={tenantId} /><input type="hidden" name="transfer_id" value={transfer.transfer_id} /><input type="hidden" name="request_id" ref={request} /><label>Motivo do estorno<textarea name="reason" required minLength={3} maxLength={1000} /></label><label><input type="checkbox" required />Confirmo o estorno integral desta transferência nas duas filiais.</label><button disabled={pending}>{pending ? "Estornando…" : "Confirmar estorno"}</button>{state.status !== "idle" && <p role={state.status === "error" ? "alert" : "status"}>{state.message}</p>}</form></details>;
}
