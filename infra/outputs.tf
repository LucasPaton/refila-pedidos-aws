output "url_api" {
  description = "Endereço público da API (a documentação fica em /docs)."
  value       = "http://${aws_instance.app.public_dns}"
}

output "aws_role_arn" {
  description = "Copie para a variável AWS_ROLE_ARN do repositório no GitHub."
  value       = aws_iam_role.deploy.arn
}

output "id_instancia" {
  description = "ID da EC2, usado no SSM Session Manager."
  value       = aws_instance.app.id
}

output "comando_sessao_ssm" {
  description = "Abre um terminal na EC2 sem SSH (precisa do plugin do Session Manager)."
  value       = "aws ssm start-session --region ${var.regiao} --target ${aws_instance.app.id}"
}

output "url_fila_pedidos" {
  value = aws_sqs_queue.pedidos.url
}

output "url_fila_dlq" {
  value = aws_sqs_queue.pedidos_dlq.url
}
