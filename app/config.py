import os

DATABASE_URL = os.environ.get("DATABASE_URL", "postgresql://pedidos:pedidos@localhost:5432/pedidos")
SQS_ENDPOINT_URL = os.environ.get("SQS_ENDPOINT_URL") or None  # vazio = AWS de verdade
FILA_PEDIDOS = os.environ.get("FILA_PEDIDOS", "pedidos")
FILA_DLQ = os.environ.get("FILA_DLQ", "pedidos-dlq")
MAX_TENTATIVAS = int(os.environ.get("MAX_TENTATIVAS", "3"))
BACKOFF_BASE_SEGUNDOS = int(os.environ.get("BACKOFF_BASE_SEGUNDOS", "2"))
# Em produção as filas vêm do Terraform; no LocalStack o app cria sozinho.
CRIAR_FILAS = os.environ.get("CRIAR_FILAS", "true").lower() == "true"
AWS_REGION = os.environ.get("AWS_REGION", "us-east-1")
