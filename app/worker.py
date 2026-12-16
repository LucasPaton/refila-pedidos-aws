"""Worker: consome a fila de pedidos e executa as etapas."""

import json
import signal

from app import config, db, etapas, fila


def backoff(tentativa):
    """Espera antes da próxima tentativa: base * 2^(n-1), no máximo 15 minutos."""
    return min(config.BACKOFF_BASE_SEGUNDOS * 2 ** (tentativa - 1), 900)


def tratar_mensagem(mensagem):
    """Processa uma mensagem do SQS. Devolve 'processado', 'repetir', 'dlq' ou 'ignorada'."""
    pedido_id = json.loads(mensagem["Body"])["pedido_id"]
    tentativa = int(mensagem["Attributes"]["ApproximateReceiveCount"])

    pedido = db.reservar_pedido(pedido_id)
    if pedido is None:
        # Já processado (ou em processamento): mensagem duplicada, descarta.
        # Limitação conhecida: se o worker morrer com o pedido 'processando', ele fica preso; um job
        # que devolva 'processando' antigo para 'pendente' resolveria.
        fila.apagar(mensagem)
        return "ignorada"

    try:
        etapas.executar(pedido)
    except etapas.EtapaFalhou as erro:
        if tentativa >= config.MAX_TENTATIVAS:
            db.marcar_falhou(pedido_id, tentativa, str(erro))
            fila.enviar_para_dlq(mensagem)
            fila.apagar(mensagem)
            return "dlq"
        db.devolver_para_pendente(pedido_id, tentativa, str(erro))
        fila.adiar(mensagem, backoff(tentativa))
        return "repetir"

    db.marcar_processado(pedido_id, tentativa)
    fila.apagar(mensagem)
    return "processado"


def main():
    parar = False

    def pedir_parada(*_):
        nonlocal parar
        parar = True

    signal.signal(signal.SIGTERM, pedir_parada)
    signal.signal(signal.SIGINT, pedir_parada)

    db.criar_tabelas()
    print("worker iniciado", flush=True)
    while not parar:
        for mensagem in fila.receber():
            resultado = tratar_mensagem(mensagem)
            print(f"mensagem {mensagem['MessageId']}: {resultado}", flush=True)


if __name__ == "__main__":
    main()
