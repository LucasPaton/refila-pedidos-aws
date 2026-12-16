"""Testes sem banco nem fila: db e fila são trocados por versões falsas."""

import json

import pytest
from fastapi.testclient import TestClient

from app import config, main, worker


def pedido_falso(simular_falha=False):
    return {
        "id": 1,
        "cliente": "ana",
        "descricao": "x",
        "valor": 10,
        "simular_falha": simular_falha,
    }


@pytest.fixture
def api(monkeypatch):
    publicados = []
    monkeypatch.setattr(
        main.db, "inserir_pedido", lambda c, d, v, s: {**pedido_falso(), "status": "pendente"}
    )
    monkeypatch.setattr(main.fila, "publicar_pedido", publicados.append)
    return TestClient(main.app), publicados


def test_post_pedido_responde_202_e_publica_na_fila(api):
    cliente, publicados = api
    r = cliente.post("/pedidos", json={"cliente": "ana", "descricao": "x", "valor": "10.50"})
    assert r.status_code == 202
    assert r.json()["status"] == "pendente"
    assert publicados == [1]


@pytest.mark.parametrize(
    "corpo",
    [
        {"cliente": "", "descricao": "x", "valor": 10},
        {"cliente": "ana", "descricao": "x", "valor": -5},
        {"cliente": "ana", "descricao": "x", "valor": 1.999},
        {"cliente": "ana", "valor": 10},
    ],
)
def test_post_pedido_invalido_responde_422(api, corpo):
    cliente, publicados = api
    assert cliente.post("/pedidos", json=corpo).status_code == 422
    assert publicados == []


def test_status_invalido_na_listagem_responde_422(api):
    cliente, _ = api
    assert cliente.get("/pedidos?status=qualquer").status_code == 422


def test_pedido_inexistente_responde_404(api, monkeypatch):
    monkeypatch.setattr(main.db, "buscar_pedido", lambda i: None)
    assert api[0].get("/pedidos/999").status_code == 404


def test_backoff_dobra_a_cada_tentativa(monkeypatch):
    monkeypatch.setattr(config, "BACKOFF_BASE_SEGUNDOS", 2)
    assert [worker.backoff(n) for n in (1, 2, 3, 20)] == [2, 4, 8, 900]


class Falsos:
    """Troca db e fila do worker e registra o que foi chamado."""

    def __init__(self, monkeypatch, pedido):
        self.chamadas = []
        self.pedido = pedido
        reg = lambda nome: lambda *a: self.chamadas.append(nome)  # noqa: E731
        monkeypatch.setattr(worker.db, "reservar_pedido", lambda i: self.pedido)
        for nome in ("marcar_processado", "marcar_falhou", "devolver_para_pendente"):
            monkeypatch.setattr(worker.db, nome, reg(nome))
        for nome in ("apagar", "adiar", "enviar_para_dlq"):
            monkeypatch.setattr(worker.fila, nome, reg(nome))
        monkeypatch.setattr(worker.etapas.time, "sleep", lambda s: None)


def mensagem(tentativa=1):
    return {
        "Body": json.dumps({"pedido_id": 1}),
        "Attributes": {"ApproximateReceiveCount": str(tentativa)},
    }


def test_worker_processa_pedido(monkeypatch):
    f = Falsos(monkeypatch, pedido_falso())
    assert worker.tratar_mensagem(mensagem()) == "processado"
    assert f.chamadas == ["marcar_processado", "apagar"]


def test_worker_ignora_mensagem_duplicada(monkeypatch):
    f = Falsos(monkeypatch, None)  # pedido já não está 'pendente'
    assert worker.tratar_mensagem(mensagem()) == "ignorada"
    assert f.chamadas == ["apagar"]


def test_worker_repete_com_backoff_se_ainda_ha_tentativas(monkeypatch):
    f = Falsos(monkeypatch, pedido_falso(simular_falha=True))
    assert worker.tratar_mensagem(mensagem(tentativa=1)) == "repetir"
    assert f.chamadas == ["devolver_para_pendente", "adiar"]


def test_worker_manda_para_dlq_na_ultima_tentativa(monkeypatch):
    f = Falsos(monkeypatch, pedido_falso(simular_falha=True))
    assert worker.tratar_mensagem(mensagem(tentativa=config.MAX_TENTATIVAS)) == "dlq"
    assert f.chamadas == ["marcar_falhou", "enviar_para_dlq", "apagar"]
