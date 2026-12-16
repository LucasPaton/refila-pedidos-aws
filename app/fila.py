"""Acesso ao Amazon SQS (ou ao LocalStack, que imita o SQS)."""

import json

import boto3

from app import config

_cliente = None
_urls = {}


def cliente():
    global _cliente
    if _cliente is None:
        # Credenciais vêm das variáveis AWS_* (ou do papel IAM na AWS).
        _cliente = boto3.client(
            "sqs", region_name=config.AWS_REGION, endpoint_url=config.SQS_ENDPOINT_URL
        )
    return _cliente


def url_da_fila(nome):
    if nome not in _urls:
        if config.CRIAR_FILAS:
            _urls[nome] = cliente().create_queue(QueueName=nome)["QueueUrl"]  # idempotente
        else:
            _urls[nome] = cliente().get_queue_url(QueueName=nome)["QueueUrl"]
    return _urls[nome]


def publicar_pedido(pedido_id):
    cliente().send_message(
        QueueUrl=url_da_fila(config.FILA_PEDIDOS), MessageBody=json.dumps({"pedido_id": pedido_id})
    )


def receber(espera=10):
    resposta = cliente().receive_message(
        QueueUrl=url_da_fila(config.FILA_PEDIDOS),
        MaxNumberOfMessages=5,
        WaitTimeSeconds=espera,
        VisibilityTimeout=30,
        AttributeNames=["ApproximateReceiveCount"],
    )
    return resposta.get("Messages", [])


def apagar(mensagem):
    cliente().delete_message(
        QueueUrl=url_da_fila(config.FILA_PEDIDOS), ReceiptHandle=mensagem["ReceiptHandle"]
    )


def adiar(mensagem, segundos):
    """Backoff: a mensagem só reaparece depois de `segundos`."""
    cliente().change_message_visibility(
        QueueUrl=url_da_fila(config.FILA_PEDIDOS),
        ReceiptHandle=mensagem["ReceiptHandle"],
        VisibilityTimeout=segundos,
    )


def enviar_para_dlq(mensagem):
    cliente().send_message(QueueUrl=url_da_fila(config.FILA_DLQ), MessageBody=mensagem["Body"])


def contar_mensagens(nome):
    """Quantidade aproximada de mensagens visíveis na fila (usado nos testes e no /saude)."""
    attrs = cliente().get_queue_attributes(
        QueueUrl=url_da_fila(nome), AttributeNames=["ApproximateNumberOfMessages"]
    )
    return int(attrs["Attributes"]["ApproximateNumberOfMessages"])
