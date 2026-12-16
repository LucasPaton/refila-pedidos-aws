"""Etapas simuladas do processamento de um pedido."""

import time


class EtapaFalhou(Exception):
    pass


def pagamento(pedido):
    if pedido["simular_falha"]:
        raise EtapaFalhou("pagamento recusado (falha simulada)")
    time.sleep(0.2)


def nota_fiscal(pedido):
    time.sleep(0.2)


def email(pedido):
    time.sleep(0.2)


def executar(pedido):
    pagamento(pedido)
    nota_fiscal(pedido)
    email(pedido)
