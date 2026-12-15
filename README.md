# API de pedidos com fila e deploy na AWS

> Em construção.

## Objetivo
API REST de pedidos em que o processamento pesado (pagamento simulado, envio de e-mail, nota) sai da requisição e vai para uma **fila**, processada por workers. O deploy é feito na **AWS** usando só o nível gratuito.

## Tecnologias previstas
- Laravel (PHP 8.3) ou FastAPI (Python 3.12)
- PostgreSQL
- Fila com RabbitMQ em desenvolvimento e Amazon SQS em produção
- Docker e Docker Compose
- Coleção do Postman com os testes da API
- GitHub Actions: testes e deploy
- AWS: EC2 ou ECS, RDS e SQS (nível gratuito)

## Roteiro
- [ ] Modelo de dados e endpoints de pedidos
- [ ] Fila e worker com novas tentativas e fila de mensagens mortas (DLQ)
- [ ] Testes automatizados e coleção do Postman
- [ ] Docker Compose para rodar tudo localmente
- [ ] CI no GitHub Actions
- [ ] Deploy na AWS com documentação de custos
