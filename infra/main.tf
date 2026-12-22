# Infra de produção: uma EC2 ARM (API, worker e Postgres em Docker Compose), filas SQS reais,
# senha do banco no SSM Parameter Store, deploy pelo GitHub Actions via OIDC + SSM e orçamento
# mensal com alerta. Sem NAT Gateway, Load Balancer, RDS ou Fargate, para ficar barato.
# `terraform destroy` remove tudo o que está aqui. Passo a passo em docs/deploy-aws.md.

locals {
  imagem = "ghcr.io/${lower(var.repositorio_github)}"
}

# ---------------------------------------------------------------- Filas SQS

resource "aws_sqs_queue" "pedidos_dlq" {
  name                      = "pedidos-dlq"
  message_retention_seconds = 1209600 # 14 dias para investigar as falhas
}

resource "aws_sqs_queue" "pedidos" {
  name                       = "pedidos"
  visibility_timeout_seconds = 30
  receive_wait_time_seconds  = 10 # long polling: menos requisições, menos custo

  # O worker já manda para a DLQ na 3ª falha; o redrive é a rede de segurança caso ele caia no meio.
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.pedidos_dlq.arn
    maxReceiveCount     = 3
  })
}

# ---------------------------------------------------------------- Senha do Postgres

resource "random_password" "postgres" {
  length  = 32
  special = false # vai dentro da DATABASE_URL; sem caracteres que precisem de escape
}

resource "aws_ssm_parameter" "senha_postgres" {
  name  = "/${var.projeto}/postgres-senha"
  type  = "SecureString"
  value = random_password.postgres.result
}

# ---------------------------------------------------------------- Papel da EC2

resource "aws_iam_role" "ec2" {
  name = "${var.projeto}-ec2"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# Acesso administrativo pelo SSM Session Manager (sem SSH e sem porta 22 aberta).
resource "aws_iam_role_policy_attachment" "ec2_ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "ec2_app" {
  name = "filas-e-senha"
  role = aws_iam_role.ec2.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "sqs:SendMessage", "sqs:ReceiveMessage", "sqs:DeleteMessage",
          "sqs:ChangeMessageVisibility", "sqs:GetQueueAttributes", "sqs:GetQueueUrl"
        ]
        Resource = [aws_sqs_queue.pedidos.arn, aws_sqs_queue.pedidos_dlq.arn]
      },
      {
        Effect   = "Allow"
        Action   = "ssm:GetParameter"
        Resource = aws_ssm_parameter.senha_postgres.arn
      }
    ]
  })
}

resource "aws_iam_instance_profile" "ec2" {
  name = "${var.projeto}-ec2"
  role = aws_iam_role.ec2.name
}

# ---------------------------------------------------------------- Rede (VPC default)

data "aws_vpc" "default" {
  default = true
}

# Só as zonas que oferecem o tipo de instância escolhido (nem toda zona tem Graviton).
data "aws_ec2_instance_type_offerings" "zonas" {
  location_type = "availability-zone"
  filter {
    name   = "instance-type"
    values = [var.tipo_instancia]
  }
}

data "aws_subnets" "publicas" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
  filter {
    name   = "default-for-az"
    values = ["true"]
  }
  filter {
    name   = "availability-zone"
    values = data.aws_ec2_instance_type_offerings.zonas.locations
  }
}

resource "aws_security_group" "api" {
  name        = "${var.projeto}-api"
  description = "HTTP publico da API; sem SSH (acesso pelo SSM)"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Saida para SQS, SSM, GHCR e atualizacoes"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---------------------------------------------------------------- EC2

data "aws_ssm_parameter" "ami_al2023_arm" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

resource "aws_instance" "app" {
  ami                    = data.aws_ssm_parameter.ami_al2023_arm.value
  instance_type          = var.tipo_instancia
  subnet_id              = sort(data.aws_subnets.publicas.ids)[0]
  vpc_security_group_ids = [aws_security_group.api.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2.name

  # Limitação conhecida: IP público dinâmico (muda se a instância for parada e ligada).
  # Um Elastic IP resolveria, mas é cobrado à parte.
  associate_public_ip_address = true

  user_data = templatefile("${path.module}/user_data.sh", {
    regiao          = var.regiao
    repositorio     = var.repositorio_github
    imagem          = local.imagem
    parametro_senha = aws_ssm_parameter.senha_postgres.name
  })
  user_data_replace_on_change = true

  # Só IMDSv2; salto 2 para os contêineres também alcançarem as credenciais do papel.
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.disco_gb
    encrypted             = true
    delete_on_termination = true
    tags                  = { Name = var.projeto }
  }

  tags = { Name = var.projeto }

  # Uma AMI nova não deve recriar a instância (o que apagaria o banco).
  lifecycle {
    ignore_changes = [ami]
  }
}

# ---------------------------------------------------------------- Deploy pelo GitHub Actions (OIDC)

resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1", "1c58a3a8518e8759bf075b76b750d4f2df264fcd"]
}

resource "aws_iam_role" "deploy" {
  name = "${var.projeto}-deploy-github"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          # Só pushes na main deste repositório podem assumir o papel.
          "token.actions.githubusercontent.com:sub" = "repo:${var.repositorio_github}:ref:refs/heads/main"
        }
      }
    }]
  })
}

# Permissão mínima: mandar comando só para esta instância e ler o resultado.
resource "aws_iam_role_policy" "deploy" {
  name = "ssm-send-command"
  role = aws_iam_role.deploy.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = "ssm:SendCommand"
        Resource = [
          aws_instance.app.arn,
          "arn:aws:ssm:${var.regiao}::document/AWS-RunShellScript"
        ]
      },
      {
        Effect   = "Allow"
        Action   = ["ssm:GetCommandInvocation", "ssm:ListCommandInvocations", "ec2:DescribeInstances"]
        Resource = "*"
      }
    ]
  })
}

# ---------------------------------------------------------------- Orçamento

resource "aws_budgets_budget" "mensal" {
  name         = "${var.projeto}-mensal"
  budget_type  = "COST"
  limit_amount = var.orcamento_mensal_usd
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.alert_email]
  }
}
