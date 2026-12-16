"""Testes com Postgres e LocalStack reais (docker compose up -d --wait postgres localstack).

Rodam só com INTEGRACAO=1, apontando para localhost.
"""

import os

import pytest

from app import config, db, fila, worker

pytestmark = pytest.mark.skipif(
    os.environ.get("INTEGRACAO") != "1", reason="defina INTEGRACAO=1 com o compose no ar"
)


@pytest.fixture(autouse=True)
def ambiente(monkeypatch):
    monkeypatch.setattr(config, "BACKOFF_BASE_SEGUNDOS", 1)
    db.criar_tabelas()
    # Esvazia as filas para um teste não enxergar mensagens do outro.
    for nome in (config.FILA_PEDIDOS, config.FILA_DLQ):
        fila.cliente().purge_queue(QueueUrl=fila.url_da_fila(nome))


def novo_pedido(simular_falha=False):
    pedido = db.inserir_pedido("cliente teste", "item", "19.90", simular_falha)
    fila.publicar_pedido(pedido["id"])
    return pedido["id"]


def receber_uma():
    mensagens = fila.receber(espera=5)
    assert len(mensagens) == 1
    return mensagens[0]


def test_pedido_vira_processado():
    pedido_id = novo_pedido()
    assert worker.tratar_mensagem(receber_uma()) == "processado"
    assert db.buscar_pedido(pedido_id)["status"] == "processado"


def test_mesma_mensagem_duas_vezes_processa_uma_vez():
    pedido_id = novo_pedido()
    mensagem = receber_uma()
    assert worker.tratar_mensagem(mensagem) == "processado"
    assert worker.tratar_mensagem(mensagem) == "ignorada"
    assert db.buscar_pedido(pedido_id)["tentativas"] == 1


def test_falha_repete_e_depois_vai_para_dlq():
    pedido_id = novo_pedido(simular_falha=True)
    for esperado in ["repetir"] * (config.MAX_TENTATIVAS - 1) + ["dlq"]:
        mensagem = fila.receber(espera=10)[0]
        assert worker.tratar_mensagem(mensagem) == esperado
    pedido = db.buscar_pedido(pedido_id)
    assert pedido["status"] == "falhou"
    assert pedido["tentativas"] == config.MAX_TENTATIVAS
    assert fila.contar_mensagens(config.FILA_DLQ) == 1
