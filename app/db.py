"""Acesso ao PostgreSQL. Todas as consultas são parametrizadas."""

import time

import psycopg
from psycopg.rows import dict_row

from app import config

SCHEMA = """
CREATE TABLE IF NOT EXISTS pedidos (
    id             SERIAL PRIMARY KEY,
    cliente        TEXT NOT NULL,
    descricao      TEXT NOT NULL,
    valor          NUMERIC(10, 2) NOT NULL,
    status         TEXT NOT NULL DEFAULT 'pendente'
                   CHECK (status IN ('pendente', 'processando', 'processado', 'falhou')),
    tentativas     INTEGER NOT NULL DEFAULT 0,
    erro           TEXT,
    simular_falha  BOOLEAN NOT NULL DEFAULT FALSE,
    criado_em      TIMESTAMPTZ NOT NULL DEFAULT now(),
    atualizado_em  TIMESTAMPTZ NOT NULL DEFAULT now()
)
"""

CAMPOS_PUBLICOS = (
    "id, cliente, descricao, valor, status, tentativas, erro, criado_em, atualizado_em"
)


def conectar():
    return psycopg.connect(config.DATABASE_URL, row_factory=dict_row)


def criar_tabelas(tentativas=20):
    """Cria a tabela; tenta de novo se o banco ainda está subindo."""
    for i in range(tentativas):
        try:
            with conectar() as con:
                con.execute(SCHEMA)
            return
        except psycopg.OperationalError:
            if i == tentativas - 1:
                raise
            time.sleep(1)


def inserir_pedido(cliente, descricao, valor, simular_falha):
    with conectar() as con:
        return con.execute(
            f"INSERT INTO pedidos (cliente, descricao, valor, simular_falha) "
            f"VALUES (%s, %s, %s, %s) RETURNING {CAMPOS_PUBLICOS}",
            (cliente, descricao, valor, simular_falha),
        ).fetchone()


def buscar_pedido(pedido_id):
    with conectar() as con:
        return con.execute(
            f"SELECT {CAMPOS_PUBLICOS} FROM pedidos WHERE id = %s", (pedido_id,)
        ).fetchone()


def listar_pedidos(status=None, limite=50):
    with conectar() as con:
        if status:
            return con.execute(
                f"SELECT {CAMPOS_PUBLICOS} FROM pedidos WHERE status = %s ORDER BY id DESC LIMIT %s",
                (status, limite),
            ).fetchall()
        return con.execute(
            f"SELECT {CAMPOS_PUBLICOS} FROM pedidos ORDER BY id DESC LIMIT %s", (limite,)
        ).fetchall()


def reservar_pedido(pedido_id):
    """Idempotência: só quem muda pendente -> processando leva o pedido.

    Uma segunda entrega da mesma mensagem não encontra mais 'pendente' e devolve None.
    """
    with conectar() as con:
        return con.execute(
            "UPDATE pedidos SET status = 'processando', atualizado_em = now() "
            "WHERE id = %s AND status = 'pendente' RETURNING *",
            (pedido_id,),
        ).fetchone()


def marcar_processado(pedido_id, tentativas):
    _atualizar(pedido_id, "processado", tentativas, None)


def marcar_falhou(pedido_id, tentativas, erro):
    _atualizar(pedido_id, "falhou", tentativas, erro)


def devolver_para_pendente(pedido_id, tentativas, erro):
    """Falha com tentativas sobrando: volta a 'pendente' para a nova tentativa."""
    _atualizar(pedido_id, "pendente", tentativas, erro)


def _atualizar(pedido_id, status, tentativas, erro):
    with conectar() as con:
        con.execute(
            "UPDATE pedidos SET status = %s, tentativas = %s, erro = %s, atualizado_em = now() "
            "WHERE id = %s",
            (status, tentativas, erro, pedido_id),
        )
