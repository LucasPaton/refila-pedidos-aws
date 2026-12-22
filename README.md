<p align="center"><img src="docs/banner.svg" width="100%" alt="ReFila: pedidos em fila com novas tentativas e DLQ, prontos para a AWS"></p>

<p align="center">
  <a href="https://github.com/LucasPaton/refila-pedidos-aws/actions/workflows/ci.yml"><img src="https://github.com/LucasPaton/refila-pedidos-aws/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/Python_3.12-0F172A?style=flat-square&logo=python&logoColor=FB923C" alt="Python 3.12">
  <img src="https://img.shields.io/badge/FastAPI-0F172A?style=flat-square&logo=fastapi&logoColor=FB923C" alt="FastAPI">
  <img src="https://img.shields.io/badge/PostgreSQL_16-0F172A?style=flat-square&logo=postgresql&logoColor=FB923C" alt="PostgreSQL 16">
  <img src="https://img.shields.io/badge/Terraform-0F172A?style=flat-square&logo=terraform&logoColor=FB923C" alt="Terraform">
</p>

**O pedido é aceito na hora e o trabalho pesado vai para uma fila: se pagamento, nota fiscal ou e-mail falham, ele volta para a fila e tenta de novo.**
A API grava o pedido, publica na fila SQS e responde `202`. Um worker processa as etapas lentas
com novas tentativas e, depois de 3 falhas, manda para a DLQ. Roda inteiro com um
`docker compose up` (LocalStack no lugar da AWS) e o mesmo código vai para a AWS.

**[Arquitetura](#arquitetura) · [Deploy na AWS](#deploy-na-aws) · [Como rodar](#como-rodar) · [Testes e CI](#testes-e-ci)**

![Arquitetura: cliente, API, fila SQS com nova tentativa por backoff, worker, DLQ e PostgreSQL](docs/arquitetura.svg)

## Visão geral

Ao criar um pedido, a API só grava no banco e publica uma mensagem na fila, respondendo
`202 Accepted` na hora. Um **worker** consome a fila e executa as etapas lentas (pagamento,
nota fiscal e e-mail, simuladas), levando o pedido a `processado` ou `falhou`.

## O que o projeto demonstra

- **Processamento assíncrono** com Amazon SQS (LocalStack no desenvolvimento e no CI).
- **Novas tentativas com backoff exponencial** e **DLQ** (fila de mensagens mortas) após 3 falhas.
- **Idempotência**: a mesma mensagem entregue duas vezes não processa o pedido duas vezes.
- **Testes unitários, de integração e de ponta a ponta**, todos rodando no GitHub Actions.
- **Deploy na AWS**: infra como código (Terraform) e deploy automático (EC2 + SQS) pelo GitHub Actions com OIDC; veja [Deploy na AWS](#deploy-na-aws).

## Arquitetura

```mermaid
flowchart LR
    C["Cliente"] -- "POST /pedidos" --> API["API FastAPI"]
    API -- "1. grava 'pendente'" --> DB[("PostgreSQL")]
    API -- "2. publica pedido_id" --> Q["SQS: pedidos"]
    Q -- "3. consome" --> W["Worker"]
    W -- "4. pendente -> processando -> processado/falhou" --> DB
    W -. "falha: devolve com backoff" .-> Q
    W -- "após 3 falhas" --> DLQ["SQS: pedidos-dlq"]
    C -- "GET /pedidos/{id}" --> API
```

| Componente | Arquivo | Papel |
|---|---|---|
| API | `app/main.py` | Rotas, validação com Pydantic, responde 202 e publica na fila |
| Banco | `app/db.py` | Consultas SQL parametrizadas; `reservar_pedido` garante a idempotência |
| Fila | `app/fila.py` | Cliente boto3 do SQS (publicar, receber, backoff, DLQ) |
| Worker | `app/worker.py` | Laço de consumo, retentativas e envio para a DLQ |
| Etapas | `app/etapas.py` | Pagamento, nota fiscal e e-mail simulados |
| Infra | `infra/`, `deploy/`, `.github/workflows/deploy.yml` | EC2, filas SQS, IAM/OIDC e orçamento; compose de produção; deploy via SSM |
| Testes | `tests/`, `scripts/teste_ponta_a_ponta.sh`, `postman/` | Unitários, integração, ponta a ponta e coleção Postman |

## Deploy na AWS

Pronto para rodar, aguardando a conta. Guia passo a passo (conta, Terraform, deploy, logs, custos e
como destruir): [`docs/deploy-aws.md`](docs/deploy-aws.md).

> **Deploy demonstrativo, não permanente.** A subida na AWS existe para comprovar o deploy real
> (portfólio): a infraestrutura é criada dentro do plano gratuito, a aplicação é testada de ponta a
> ponta na nuvem, as evidências ficam registradas em [`docs/evidencias-aws/`](docs/evidencias-aws/)
> e tudo é apagado com `terraform destroy`. Não há intenção de manter o serviço no ar pagando.
> Para ver funcionando a qualquer momento, rode localmente com Docker Compose (seção "Como rodar").

```mermaid
flowchart LR
    GH["GitHub Actions"] -- "build arm64" --> GHCR["GHCR"]
    GH -- "OIDC + SSM send-command" --> EC2
    U["Internet"] -- "HTTP :80" --> EC2
    subgraph AWS["AWS (VPC default)"]
        subgraph EC2["EC2 t4g.small: Docker Compose"]
            API["api"] & W["worker"] --> PG[("postgres")]
        end
        API --> Q["SQS pedidos"] --> W
        W --> DLQ["SQS pedidos-dlq"]
        SSM["Parameter Store: senha"] -.-> EC2
    end
    GHCR -. "pull" .-> EC2
```

O CI compila a imagem `linux/arm64` em todo push, publica no GHCR na `main` e, se a variável
`AWS_ROLE_ARN` existir no repositório, atualiza a EC2 com `docker compose pull && up -d`.
Um orçamento de US$ 10/mês avisa por e-mail antes de qualquer surpresa.

## Como rodar

Requisito: Docker com Docker Compose.

```bash
git clone https://github.com/LucasPaton/refila-pedidos-aws.git
cd refila-pedidos-aws
docker compose up -d --build --wait
./scripts/teste_ponta_a_ponta.sh
```

Crie um pedido e consulte:

```bash
curl -X POST http://localhost:8000/pedidos -H 'Content-Type: application/json' \
  -d '{"cliente":"Ana","descricao":"Teclado mecânico","valor":"249.90"}'
curl http://localhost:8000/pedidos/1
```

Documentação interativa: <http://localhost:8000/docs>. Para desligar: `docker compose down -v`.

### Rotas da API

| Método | Rota | Descrição |
|---|---|---|
| POST | `/pedidos` | Cria o pedido (`cliente`, `descricao`, `valor`) e responde 202 com status `pendente` |
| GET | `/pedidos/{id}` | Consulta um pedido (404 se não existir) |
| GET | `/pedidos?status=` | Lista por status: `pendente`, `processando`, `processado` ou `falhou` |
| GET | `/saude` | Verifica banco e fila |
| GET | `/dlq` | Quantidade de mensagens na fila de mensagens mortas |

`simular_falha: true` no corpo do POST faz o pagamento falhar, para demonstrar retentativas e DLQ.
A coleção do Postman está em `postman/api-pedidos.postman_collection.json`.

## Testes e CI

```bash
python -m venv .venv && . .venv/bin/activate
pip install -r requirements-dev.txt
ruff check . && ruff format --check .
pytest                                   # unitários (sem banco nem fila)

docker compose up -d --wait postgres localstack
INTEGRACAO=1 pytest tests/test_integracao.py   # banco e SQS reais
```

O teste de ponta a ponta (`scripts/teste_ponta_a_ponta.sh`) cria pedidos, espera o worker, confere
os status, força uma falha e confere que ela foi para a DLQ. O CI (`.github/workflows/ci.yml`)
roda tudo isso a cada push.

## Decisões técnicas

- **Um só tipo de fila (SQS).** O LocalStack imita o SQS localmente, então o código é o mesmo
  no computador, no CI e na AWS; só muda a variável `SQS_ENDPOINT_URL`.
- **Idempotência no banco.** O worker só processa quem consegue mudar o pedido de `pendente` para
  `processando` (`UPDATE ... WHERE status = 'pendente'`). Uma entrega repetida não encontra
  `pendente` e é descartada.
- **Backoff com a visibilidade da mensagem.** Em caso de falha o worker usa
  `ChangeMessageVisibility` (espera 1x, 2x, 4x a base); a contagem de entregas vem do próprio SQS.
- **DLQ enviada pelo worker.** Na última tentativa o worker grava `falhou` no banco e publica na
  DLQ, assim o status do pedido e a fila nunca ficam em desacordo.
- **Tudo numa EC2 ARM** (API, worker e Postgres em Compose), sem RDS, NAT Gateway nem Load Balancer,
  para caber no plano gratuito; deploy por SSM, sem SSH aberto e sem chave da AWS guardada no GitHub.

## Limitações e próximos passos

Simplificações assumidas: sem autenticação, sem migrações (a tabela é criada na inicialização),
sem padrão outbox (se a fila cair logo após gravar o pedido, ele é marcado `falhou` e a API
responde 503) e um pedido preso em `processando` por queda do worker não é recuperado automaticamente.

- Rodar o deploy demonstrativo na AWS (`docs/deploy-aws.md`, roteiro "Subir, registrar e destruir"), guardar as evidências em `docs/evidencias-aws/` e destruir tudo.
- Padrão outbox para não perder mensagem se a fila falhar.
- Recuperar pedidos presos em `processando`.
- Autenticação e paginação na listagem.

## Autor

Lucas Paton · [LinkedIn](https://www.linkedin.com/in/lucas-paton-120620268) · [GitHub](https://github.com/LucasPaton)
