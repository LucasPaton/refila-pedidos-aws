# Deploy na AWS (nível gratuito)

Nada disto foi executado pelo repositório: é um passo a passo para você rodar com a sua conta.
Arquitetura: **uma EC2** com Docker Compose (API, worker e Postgres em contêiner) e **duas filas SQS**
(`pedidos` e `pedidos-dlq`). Escolhi Postgres na própria EC2 em vez de RDS para ficar no nível
gratuito sem surpresa (veja "Alternativa: RDS" no fim).

## Estimativa de custo

| Recurso | Nível gratuito | Fora dele (us-east-1, aproximado) |
|---|---|---|
| EC2 `t3.micro` (ou `t2.micro`) | 750 h/mês por 12 meses | ~US$ 8/mês |
| Disco EBS 20 GB | 30 GB por 12 meses | ~US$ 1,6/mês |
| SQS | 1 milhão de requisições/mês, sempre grátis | US$ 0,40 por milhão |
| IP público IPv4 | 750 h/mês por 12 meses (com a EC2) | ~US$ 3,6/mês |
| Transferência de saída | 100 GB/mês | US$ 0,09/GB |

Para um projeto de demonstração, o gasto esperado é **US$ 0** nos primeiros 12 meses de conta.
Confira os valores atuais em <https://aws.amazon.com/free/>; eles mudam.

## Como não gerar cobrança

1. Crie um **alerta de orçamento**: Billing -> Budgets -> "Zero spend budget" (avisa por e-mail ao primeiro centavo).
2. Use **uma** instância `t3.micro`/`t2.micro` (a elegível na sua região) e nada além do que está aqui.
3. Não crie NAT Gateway, Load Balancer nem RDS Multi-AZ: não são gratuitos.
4. Quando terminar a demonstração, **destrua tudo** (seção "Desligar"). Instância parada ainda cobra disco e IP.
5. Use o IAM com um usuário próprio (não a conta raiz) e ative MFA.

## Passo a passo

### 1. Filas e permissões (Terraform)

```bash
cd infra
terraform init
terraform apply
```

Anote as saídas. O Terraform cria `pedidos`, `pedidos-dlq` e um perfil IAM (`ec2-api-pedidos`)
que dá à EC2 permissão de usar só essas filas, sem chaves de acesso no servidor.

### 2. EC2

1. EC2 -> Launch instance: **Ubuntu 24.04**, `t3.micro`, disco 20 GB.
2. Em "Advanced details" -> **IAM instance profile**: `ec2-api-pedidos`.
3. Security group: SSH (22) só do **seu IP**; TCP 8000 do seu IP (ou de todos, se quiser mostrar a demo).
4. Par de chaves: baixe o `.pem` e guarde fora do repositório.

### 3. Instalar Docker e subir a aplicação

```bash
ssh -i chave.pem ubuntu@IP_DA_EC2
sudo apt-get update && sudo apt-get install -y docker.io docker-compose-v2 git
sudo usermod -aG docker ubuntu && newgrp docker

git clone https://github.com/LucasPaton/esteira-pedidos-fila-aws.git
cd esteira-pedidos-fila-aws
cp docker-compose.yml docker-compose.aws.yml   # edite como abaixo
```

Em `docker-compose.aws.yml` (na EC2): remova o serviço `localstack` e a dependência dele,
e no bloco `x-ambiente` troque:

```yaml
  SQS_ENDPOINT_URL: ""        # vazio = SQS de verdade
  AWS_REGION: us-east-1
  CRIAR_FILAS: "false"        # o Terraform já criou as filas
  BACKOFF_BASE_SEGUNDOS: "2"
  DATABASE_URL: postgresql://pedidos:TROQUE_ESTA_SENHA@postgres:5432/pedidos
# e remova AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY: o perfil IAM da EC2 fornece as credenciais
```

Troque também a senha em `POSTGRES_PASSWORD` do serviço `postgres` e **não exponha a porta 5432**.

```bash
docker compose -f docker-compose.aws.yml up -d --build --wait
curl http://localhost:8000/saude
```

### 4. Testar

De fora da EC2, aponte a coleção do Postman (`postman/`) para `http://IP_DA_EC2:8000`
(variável `base_url`) ou use `API=http://IP_DA_EC2:8000 ./scripts/teste_ponta_a_ponta.sh`.
No console da AWS (SQS -> `pedidos-dlq` -> "Poll for messages") dá para ver as mensagens mortas.

## Desligar (evita cobrança)

```bash
cd infra && terraform destroy          # remove filas e perfil IAM
```

No console: EC2 -> Instances -> **Terminate** a instância (e confira em Volumes e Elastic IPs
que nada ficou sobrando). Depois olhe Billing -> Bills no dia seguinte.

## Alternativa: RDS

Crie um RDS PostgreSQL `db.t3.micro` (ou `db.t4g.micro`) de 20 GB, **sem Multi-AZ** e sem acesso público,
com security group que só aceita a porta 5432 vindo do security group da EC2. Depois use o endpoint
dele no `DATABASE_URL` e remova o serviço `postgres` do compose. O RDS também é gratuito por 12 meses
(750 h/mês), mas confira a elegibilidade da sua conta.
