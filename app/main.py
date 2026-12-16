from contextlib import asynccontextmanager
from decimal import Decimal
from typing import Literal

from fastapi import FastAPI, HTTPException, Query
from pydantic import BaseModel, Field

from app import config, db, fila

Status = Literal["pendente", "processando", "processado", "falhou"]


class PedidoNovo(BaseModel):
    cliente: str = Field(min_length=1, max_length=100)
    descricao: str = Field(min_length=1, max_length=500)
    valor: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    # Só para demonstração: faz o pagamento falhar e exercita retentativas e DLQ.
    simular_falha: bool = False


@asynccontextmanager
async def ciclo_de_vida(app):
    db.criar_tabelas()
    fila.url_da_fila(config.FILA_PEDIDOS)
    fila.url_da_fila(config.FILA_DLQ)
    yield


app = FastAPI(title="API de pedidos", lifespan=ciclo_de_vida)


@app.post("/pedidos", status_code=202)
def criar_pedido(novo: PedidoNovo):
    pedido = db.inserir_pedido(novo.cliente, novo.descricao, novo.valor, novo.simular_falha)
    try:
        fila.publicar_pedido(pedido["id"])
    except Exception as erro:
        # Limitação conhecida: sem outbox; se a fila cair o pedido fica 'falhou' e o cliente tenta de novo.
        db.marcar_falhou(pedido["id"], 0, f"não foi possível publicar na fila: {erro}")
        raise HTTPException(503, "Fila indisponível, tente novamente") from erro
    return pedido


@app.get("/pedidos/{pedido_id}")
def obter_pedido(pedido_id: int):
    pedido = db.buscar_pedido(pedido_id)
    if pedido is None:
        raise HTTPException(404, "Pedido não encontrado")
    return pedido


@app.get("/pedidos")
def listar_pedidos(status: Status | None = None, limite: int = Query(50, ge=1, le=200)):
    return db.listar_pedidos(status, limite)


@app.get("/saude")
def saude():
    try:
        db.listar_pedidos(limite=1)
        fila.contar_mensagens(config.FILA_PEDIDOS)
    except Exception as erro:
        raise HTTPException(503, f"indisponível: {erro}") from erro
    return {"status": "ok"}


@app.get("/dlq")
def mensagens_na_dlq():
    """Quantas mensagens estão na fila de mensagens mortas (usado no teste de ponta a ponta)."""
    return {"mensagens": fila.contar_mensagens(config.FILA_DLQ)}
