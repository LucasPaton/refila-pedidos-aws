# Deploy na AWS (plano gratuito)

Passo a passo para colocar a API no ar numa conta nova da AWS. Todo o código já está pronto
(Terraform em `infra/`, compose de produção em `deploy/` e o workflow `.github/workflows/deploy.yml`);
falta só a conta.

## O que vai ser criado

```mermaid
flowchart LR
    U["Internet"] -- "HTTP :80" --> EC2
    subgraph AWS["Conta AWS (VPC default, subnet pública)"]
        subgraph EC2["EC2 t4g.small (Amazon Linux 2023, ARM)"]
            API["api"] --- PG[("postgres<br/>disco gp3 20 GB")]
            W["worker"] --- PG
        end
        API --> Q["SQS pedidos"]
        Q --> W
        W --> DLQ["SQS pedidos-dlq"]
        SSM["SSM Parameter Store<br/>senha do Postgres"] -.-> EC2
        B["Budget US$ 10/mês<br/>alerta por e-mail"]
    end
    GH["GitHub Actions"] -- "imagem arm64" --> GHCR["GHCR"]
    GHCR -. "docker compose pull" .-> EC2
    GH -- "OIDC + SSM send-command" --> EC2
```

| Recurso | Por quê |
|---|---|
| 1 EC2 `t4g.small` com Docker Compose | Roda API, worker e Postgres. Sem RDS, Fargate, NAT Gateway ou Load Balancer (custo). |
| Security group só com a porta 80 | SSH desligado; o acesso administrativo é pelo **SSM Session Manager**. |
| Filas `pedidos` e `pedidos-dlq` | SQS real; redrive para a DLQ após 3 recebimentos (o worker já faz isso, o redrive é a garantia). |
| Papel IAM da EC2 | Credenciais temporárias para SQS e para ler a senha; nenhuma chave fixa no servidor. |
| Parâmetro SecureString | Senha aleatória do Postgres, gerada pelo Terraform. |
| Provedor OIDC + papel de deploy | O GitHub Actions entra na AWS sem chave guardada; só pode mandar comando para esta EC2. |
| Budget mensal de US$ 10 | Alerta por e-mail em 80% do gasto real e em 100% do previsto. |

## Objetivo: subir, registrar e destruir

Este deploy é **demonstrativo, para portfólio**. A ideia não é manter o serviço no ar (isso custaria
cerca de US$ 15-20/mês depois do plano gratuito), e sim provar que ele roda de verdade na AWS:

1. Criar a infraestrutura com o Terraform e fazer o primeiro deploy (passos 1 a 6).
2. Testar na nuvem: criar pedidos, ver o worker processar, forçar uma falha e conferir a DLQ.
3. Registrar evidências em `docs/evidencias-aws/` (veja o roteiro no fim deste guia).
4. Rodar `terraform destroy` no mesmo dia e conferir no *Billing* que nada ficou ligado.

Tudo isso cabe com folga nos créditos do plano gratuito: nenhuma cobrança.

## Custos esperados

- **No plano gratuito** (conta nova, 6 meses ou até acabarem os créditos): a AWS **não cobra**; o uso
  sai dos créditos. `t4g.small` é elegível. Se os créditos acabarem antes, a conta é suspensa, não cobrada.
- **Depois, em plano pago**, estimativa em us-east-1: EC2 `t4g.small` ~US$ 12, disco 20 GB ~US$ 1,60,
  IPv4 público ~US$ 3,60, SQS centavos. **Total: ~US$ 15-20/mês.** Destrua tudo quando não estiver usando.

Valores mudam: confira em <https://aws.amazon.com/free/> e na calculadora <https://calculator.aws/>.

## 1. Criar a conta

1. Acesse <https://aws.amazon.com/free/> e crie a conta escolhendo o **plano gratuito (Free plan)**.
   Vai pedir cartão para verificação; no plano gratuito ele não é cobrado.
2. Entre como **usuário raiz** (o e-mail do cadastro) e ative o **MFA**: menu da conta (canto superior
   direito) -> *Security credentials* -> *Assign MFA device* -> aplicativo autenticador.
3. Não crie chaves de acesso para o usuário raiz. Ele só serve para cobrança e emergências.

## 2. Usuário para rodar o Terraform

Recomendado: **IAM Identity Center** (login pelo navegador, credenciais temporárias).

1. No console, busque *IAM Identity Center* -> *Enable*.
2. *Users* -> *Add user* (seu nome e e-mail) e conclua o convite pelo e-mail recebido, ativando MFA.
3. *Permission sets* -> *Create* -> *Predefined* -> `AdministratorAccess`.
4. *AWS accounts* -> marque a conta -> *Assign users or groups* -> seu usuário + o permission set.
5. Anote a **AWS access portal URL** (aparece no painel do Identity Center).

No seu computador instale: [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html),
[Terraform](https://developer.hashicorp.com/terraform/install) (1.6 ou mais novo) e o
[plugin do Session Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html).
Depois:

```bash
aws configure sso          # cole a URL do portal, região us-east-1, nome do perfil: refila
aws sso login --profile refila
export AWS_PROFILE=refila  # no PowerShell: $env:AWS_PROFILE = "refila"
aws sts get-caller-identity   # deve mostrar o número da conta
```

Alternativa mais simples (menos segura): usuário IAM com `AdministratorAccess` e chave de acesso
via `aws configure`. Se usar, apague a chave quando terminar.

## 3. Publicar a imagem

O deploy usa a imagem `ghcr.io/lucaspaton/refila-pedidos-aws`, que o CI publica a cada push na `main`
(depois que todos os testes passam). Confira em GitHub -> seu perfil -> *Packages*. Se o pacote estiver
privado, abra-o -> *Package settings* -> *Change visibility* -> **Public** (a EC2 baixa sem login).

## 4. Criar a infraestrutura

```bash
cd infra
terraform init
terraform apply -var="alert_email=SEU_EMAIL"
```

Revise o plano e digite `yes`. Leva uns 2 minutos. Ao final aparecem os outputs:

| Output | Uso |
|---|---|
| `url_api` | Endereço público da API (`/docs` para a documentação interativa) |
| `aws_role_arn` | Vai para a variável do GitHub (próximo passo) |
| `id_instancia`, `comando_sessao_ssm` | Acesso ao servidor pelo Session Manager |

- Você vai receber um e-mail da AWS sobre o orçamento; não precisa confirmar nada.
- A EC2 instala Docker no primeiro boot e já sobe a aplicação; espere 3-5 minutos e teste
  `curl URL_API/saude`.
- **Estado local**: o Terraform guarda o que criou em `infra/terraform.tfstate` (fora do Git, pelo
  `.gitignore`). Não apague esse arquivo enquanto a infra existir; sem ele o `destroy` não funciona.
  Ele contém a senha do banco, então trate como segredo. Commite o `infra/.terraform.lock.hcl` gerado
  pelo `init`, que fixa as versões dos providers.

## 5. Ligar o deploy automático

No GitHub: repositório -> *Settings* -> *Secrets and variables* -> *Actions* -> aba **Variables** ->
*New repository variable*:

- `AWS_ROLE_ARN` = valor do output `aws_role_arn` (`terraform output -raw aws_role_arn`).
- `AWS_REGION` = só se não usar `us-east-1`.

É uma **variável**, não um segredo: o ARN não dá acesso sozinho. Só pushes na `main` deste
repositório conseguem assumir o papel (regra do OIDC no Terraform).

## 6. Primeiro deploy

Faça um push na `main` (ou em *Actions* -> CI -> último run da main -> *Re-run all jobs*). O job
`imagem-e-deploy / deploy` assume o papel via OIDC e roda na EC2, pelo SSM:

```bash
/opt/refila/deploy.sh <sha do commit>   # baixa o compose do commit, docker compose pull && up -d
```

Teste de fora:

```bash
API=$(terraform -chdir=infra output -raw url_api) ./scripts/teste_ponta_a_ponta.sh
```

## Logs e manutenção (sem SSH)

```bash
aws ssm start-session --target $(terraform -chdir=infra output -raw id_instancia)
# dentro da sessão:
sudo -i
cd /opt/refila
docker compose ps
docker compose logs -f --tail=100 worker
cat /var/log/cloud-init-output.log   # log do primeiro boot (instalação do Docker)
```

Também dá para abrir a sessão pelo console: EC2 -> instância -> *Connect* -> *Session Manager*.
Mensagens mortas: console -> SQS -> `pedidos-dlq` -> *Send and receive messages* -> *Poll for messages*.

## Destruir tudo

```bash
cd infra
terraform destroy -var="alert_email=SEU_EMAIL"
```

Isso apaga EC2 (com o disco e o banco), filas, parâmetro, papéis, provedor OIDC e orçamento.
Depois remova a variável `AWS_ROLE_ARN` do GitHub (senão o deploy da próxima push falha) e confira
no dia seguinte em *Billing* -> *Bills* que nada ficou cobrando.

## Limitações conhecidas

- IP público dinâmico: muda se a instância for parada e ligada (Elastic IP custa à parte).
- Sem HTTPS: para isso, um domínio + Caddy/Let's Encrypt na própria EC2 resolve sem Load Balancer.
- Postgres sem backup automático: snapshot do volume EBS ou `pg_dump` agendado se os dados importarem.
- Mudar `infra/user_data.sh` recria a EC2 (e apaga o banco).

## Roteiro de evidências (antes do destroy)

Salve em `docs/evidencias-aws/` (sem dados pessoais, sem ID da conta, sem ARN completo):

- `saida-terraform-apply.txt`: o resumo final do `terraform apply` (`Apply complete! Resources: N added`), com IDs de conta mascarados;
- `api-docs.png`: a página `/docs` da API aberta pela URL pública;
- `pedido-processado.txt`: um `curl` criando um pedido e outro consultando, já com status `processado`;
- `dlq.txt`: um pedido com `simular_falha: true` e o `GET /dlq` mostrando a mensagem na fila de mensagens mortas;
- `deploy-actions.png`: o run do GitHub Actions com o job de deploy verde;
- `saida-terraform-destroy.txt`: o `Destroy complete!`.

Depois, atualize a seção "Deploy na AWS" do README com a data em que o teste foi feito.

