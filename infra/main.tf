# Terraform das filas SQS (as duas filas cabem no nível gratuito: 1 milhão de requisições/mês).
# A EC2 e o Postgres seguem o passo a passo em docs/deploy-aws.md.
# Não foi aplicado: o Lucas roda `terraform apply` com as credenciais dele.

terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

variable "regiao" {
  type    = string
  default = "us-east-1"
}

provider "aws" {
  region = var.regiao
}

resource "aws_sqs_queue" "pedidos_dlq" {
  name                      = "pedidos-dlq"
  message_retention_seconds = 1209600 # 14 dias para investigar as falhas
}

resource "aws_sqs_queue" "pedidos" {
  name                       = "pedidos"
  visibility_timeout_seconds = 30
  receive_wait_time_seconds  = 10 # long polling: menos requisições, menos custo
}

# Papel para a EC2 enviar e receber nas duas filas, sem chaves no servidor.
resource "aws_iam_role" "ec2_pedidos" {
  name = "ec2-api-pedidos"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "sqs_pedidos" {
  name = "sqs-pedidos"
  role = aws_iam_role.ec2_pedidos.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "sqs:SendMessage", "sqs:ReceiveMessage", "sqs:DeleteMessage",
        "sqs:ChangeMessageVisibility", "sqs:GetQueueAttributes", "sqs:GetQueueUrl"
      ]
      Resource = [aws_sqs_queue.pedidos.arn, aws_sqs_queue.pedidos_dlq.arn]
    }]
  })
}

resource "aws_iam_instance_profile" "ec2_pedidos" {
  name = "ec2-api-pedidos"
  role = aws_iam_role.ec2_pedidos.name
}

output "url_fila_pedidos" {
  value = aws_sqs_queue.pedidos.url
}

output "url_fila_dlq" {
  value = aws_sqs_queue.pedidos_dlq.url
}

output "perfil_iam_da_ec2" {
  value = aws_iam_instance_profile.ec2_pedidos.name
}
